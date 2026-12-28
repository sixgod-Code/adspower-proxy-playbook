#!/usr/bin/env bash
# test_ports.sh — 通过 SOCKS5 并发测试本地代理端口，失败自动重试 1 次，输出 TSV。
#
# 环境变量：
#   PROXY_DIR    工作目录，默认 $HOME/adspower-proxies
#   CONFIG       mihomo 配置文件（用于自动读取实际监听端口），默认 $PROXY_DIR/mihomo_multiport.yaml
#   OUT          输出 TSV 路径，默认 $PROXY_DIR/test_raw.tsv
#   LISTEN_HOST  代理监听地址，默认自动从 CONFIG 读取（回退 127.0.0.1）
#   PROXY_AUTH   可选：SOCKS5 认证凭据（username:password），通过临时 600 配置文件传给 curl，不暴露在进程命令行
#   PORTS        可选：显式指定空格分隔的端口列表，例如 "20001 20002 20005"
#   PORT_START   可选：手动指定起始端口（未指定 PORTS 且无 CONFIG 时默认 20001）
#   PORT_END     可选：手动指定结束端口（未指定 PORTS 且无 CONFIG 时默认 20014）
#   MAX_JOBS     最大并发测试数（避免触发接口限流），默认 8
#   TIMEOUT      单次请求超时秒数，默认 20
#   PRIMARY_URL  主检测接口，默认 https://ipinfo.io/json
#   FALLBACK_URL 备用检测接口，默认 "http://ip-api.com/json/?fields=status,query,country,countryCode,city,isp"
#
# 输出列（TSV）：port  attempt  result  time_total  exit_ip|country|city|org
set -uo pipefail

PROXY_DIR="${PROXY_DIR:-$HOME/adspower-proxies}"
CONFIG="${CONFIG:-$PROXY_DIR/mihomo_multiport.yaml}"
OUT="${OUT:-$PROXY_DIR/test_raw.tsv}"
LISTEN_HOST="${LISTEN_HOST:-}"
PROXY_AUTH="${PROXY_AUTH:-}"
MAX_JOBS="${MAX_JOBS:-8}"
TIMEOUT="${TIMEOUT:-20}"
PRIMARY_URL="${PRIMARY_URL:-https://ipinfo.io/json}"
FALLBACK_URL="${FALLBACK_URL:-http://ip-api.com/json/?fields=status,query,country,countryCode,city,isp}"

command -v curl >/dev/null 2>&1 || { echo "错误：缺少 curl 命令" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "错误：缺少 python3 命令" >&2; exit 1; }

# 确定待测端口列表：显式 PORTS > 显式 PORT_START/PORT_END > 从 CONFIG 读取 > 默认 20001-20014
PORTS_LIST=()
if [ -n "${PORTS:-}" ]; then
  read -r -a PORTS_LIST <<< "$PORTS"
elif [ -n "${PORT_START:-}" ] || [ -n "${PORT_END:-}" ]; then
  ps="${PORT_START:-20001}"
  pe="${PORT_END:-20014}"
  mapfile -t PORTS_LIST < <(seq "$ps" "$pe")
elif [ -f "$CONFIG" ]; then
  cfg_ports=$(python3 - "$CONFIG" <<'PY' 2>/dev/null || true
import re, sys
path = sys.argv[1]
try:
    import yaml
    d = yaml.safe_load(open(path, encoding="utf-8")) or {}
    ps = sorted({int(x["port"]) for x in (d.get("listeners") or []) if isinstance(x, dict) and "port" in x})
    if ps:
        print("\n".join(str(p) for p in ps))
        sys.exit(0)
except Exception:
    pass
# 回退：从 listeners 段正则提取 port
in_listeners = False
ps = []
for line in open(path, encoding="utf-8"):
    if re.match(r"^listeners:\s*$", line):
        in_listeners = True
        continue
    if in_listeners and re.match(r"^[A-Za-z0-9_-]+:", line):
        break
    if in_listeners:
        m = re.match(r"^\s+port:\s*(\d{2,5})\b", line)
        if m:
            ps.append(int(m.group(1)))
if ps:
    print("\n".join(str(p) for p in sorted(set(ps))))
PY
  )
  if [ -n "$cfg_ports" ]; then
    mapfile -t PORTS_LIST <<< "$cfg_ports"
  fi
fi

if [ "${#PORTS_LIST[@]}" -eq 0 ]; then
  mapfile -t PORTS_LIST < <(seq 20001 20014)
fi

mkdir -p "$PROXY_DIR"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

# 自动从 CONFIG 读取 listen 地址（若未显式指定 LISTEN_HOST）
if [ -z "$LISTEN_HOST" ] && [ -f "$CONFIG" ]; then
  LISTEN_HOST=$(python3 - "$CONFIG" <<'PY' 2>/dev/null || true
import sys
try:
    import yaml
    d = yaml.safe_load(open(sys.argv[1], encoding="utf-8")) or {}
    for item in (d.get("listeners") or []):
        if isinstance(item, dict) and item.get("listen"):
            print(str(item["listen"]).strip())
            break
except Exception:
    pass
PY
  )
fi
LISTEN_HOST="${LISTEN_HOST:-127.0.0.1}"

# 若指定 PROXY_AUTH，写入 0600 临时 curl 配置文件避免密码出现在 ps 命令行
CURL_AUTH_CFG=""
if [ -n "$PROXY_AUTH" ]; then
  CURL_AUTH_CFG="$TMP_DIR/curl_auth.cfg"
  (
    umask 077
    printf 'proxy-user = "%s"\n' "${PROXY_AUTH//\"/\\\"}" > "$CURL_AUTH_CFG"
  )
fi

parse_json() {
  python3 - "$1" <<'PY'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        d = json.load(f)
    if not isinstance(d, dict):
        print("")
        sys.exit(0)
    # ip-api.com 限流或报错时会返回 HTTP 200 + {"status": "fail", ...}
    if str(d.get("status", "")).lower() == "fail":
        print("")
        sys.exit(0)
    ip = d.get("ip") or d.get("query") or ""
    # 优先取两字母国家码（ip-api.com 同时返回 country 全称与 countryCode 两字母码；ipinfo.io 只有 country 两字母码）
    country = d.get("countryCode") or d.get("country") or ""
    city = d.get("city") or ""
    org = d.get("org") or d.get("isp") or ""
    vals = [ip, country, city, org]
    print("|".join(str(v).replace("|", "/").replace("\t", " ").replace("\r", " ").replace("\n", " ") for v in vals))
except Exception:
    print("")
PY
}

curl_via_socks() {
  local port="$1" url="$2" out_file="$3"
  local extra=()
  [ -n "$CURL_AUTH_CFG" ] && extra+=(-K "$CURL_AUTH_CFG")
  env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u all_proxy -u ALL_PROXY \
    curl "${extra[@]}" -sS --socks5-hostname "${LISTEN_HOST}:$port" --max-time "$TIMEOUT" -o "$out_file" -w '%{time_total}' "$url" 2>/dev/null
}

test_one() {
  local p="$1" attempt="$2" body rc t info res_file
  body="$TMP_DIR/body_${p}_${attempt}.json"
  res_file="$TMP_DIR/res_${p}_${attempt}.tsv"

  t=$(curl_via_socks "$p" "$PRIMARY_URL" "$body")
  rc=$?
  info=$(parse_json "$body")

  if [ "$rc" -ne 0 ] || [ -z "${info%%|*}" ]; then
    t=$(curl_via_socks "$p" "$FALLBACK_URL" "$body")
    rc=$?
    info=$(parse_json "$body")
  fi

  t="${t:-0.000000}"
  if [ "$rc" -eq 0 ] && [ -n "$info" ] && [ -n "${info%%|*}" ]; then
    printf '%s\t%s\tok\t%s\t%s\n' "$p" "$attempt" "$t" "$info" > "$res_file"
  else
    printf '%s\t%s\tfail(rc=%s)\t%s\t\n' "$p" "$attempt" "$rc" "$t" > "$res_file"
  fi
}

run_batch() {
  local attempt="$1"
  shift
  local p
  for p in "$@"; do
    while [ "$(jobs -pr | wc -l)" -ge "$MAX_JOBS" ]; do
      sleep 0.2
    done
    test_one "$p" "$attempt" &
  done
  wait
}

# 第一轮测试
run_batch 1 "${PORTS_LIST[@]}"

# 收集首轮失败端口并重试 1 次
FAILED_PORTS=()
for p in "${PORTS_LIST[@]}"; do
  f="$TMP_DIR/res_${p}_1.tsv"
  if [ -f "$f" ] && awk -F'\t' '$3!="ok"{exit 0} {exit 1}' "$f"; then
    FAILED_PORTS+=("$p")
  fi
done

if [ "${#FAILED_PORTS[@]}" -gt 0 ]; then
  run_batch 2 "${FAILED_PORTS[@]}"
fi

# 无竞争合并结果并按端口与轮次排序
: > "$OUT"
for f in "$TMP_DIR"/res_*.tsv; do
  [ -f "$f" ] && cat "$f" >> "$OUT"
done
sort -k1,1n -k2,2n "$OUT" -o "$OUT"
cat "$OUT"

ok=$(awk -F'\t' '$3=="ok" {print $1}' "$OUT" | sort -u | wc -l | tr -d ' ')
total="${#PORTS_LIST[@]}"
echo "可用端口：$ok / $total（结果已写入 $OUT）" >&2
