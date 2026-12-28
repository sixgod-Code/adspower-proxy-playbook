#!/usr/bin/env bash
# start.sh — 安全启动 mihomo 本地多端口实例（自动检查配置防暴露与端口冲突）。
#
# 环境变量（均有合理默认值）：
#   PROXY_DIR    工作与配置目录，默认 $HOME/adspower-proxies
#   MIHOMO_BIN   mihomo 可执行文件路径，默认自动查找 PATH 中的 mihomo 或 $HOME/.local/bin/mihomo
#   CONFIG       配置文件路径，默认 $PROXY_DIR/mihomo_multiport.yaml
#   LOG          日志文件路径，默认 $PROXY_DIR/mihomo.log
#   PID_FILE          PID 文件路径，默认 $PROXY_DIR/mihomo.pid
#   ALLOW_LAN_LISTEN  设为 1 时允许监听具体内网 IP（要求配置了鉴权且禁止 0.0.0.0），默认 0（仅允许 127.0.0.1）
#   PORT_START        兜底端口范围起点（仅在无法解析配置时使用），默认 20001
#   PORT_END          兜底端口范围终点（仅在无法解析配置时使用），默认 20014
set -euo pipefail

PROXY_DIR="${PROXY_DIR:-$HOME/adspower-proxies}"
DEFAULT_BIN="$(command -v mihomo 2>/dev/null || echo "$HOME/.local/bin/mihomo")"
MIHOMO_BIN="${MIHOMO_BIN:-$DEFAULT_BIN}"
CONFIG="${CONFIG:-$PROXY_DIR/mihomo_multiport.yaml}"
LOG="${LOG:-$PROXY_DIR/mihomo.log}"
PID_FILE="${PID_FILE:-$PROXY_DIR/mihomo.pid}"
ALLOW_LAN_LISTEN="${ALLOW_LAN_LISTEN:-0}"
PORT_START="${PORT_START:-20001}"
PORT_END="${PORT_END:-20014}"

[ -x "$MIHOMO_BIN" ] || { echo "错误：找不到可执行的 mihomo：$MIHOMO_BIN（可通过 MIHOMO_BIN 指定）" >&2; exit 1; }
[ -f "$CONFIG" ] || { echo "错误：找不到配置文件：$CONFIG" >&2; exit 1; }

# 校验配置安全（默认仅 127.0.0.1；ALLOW_LAN_LISTEN=1 时允许具体内网 IP 但强制鉴权且严禁 0.0.0.0），并提取监听端口
PORTS_RAW=""
EXPECTED_LISTEN="127.0.0.1"
if command -v python3 >/dev/null 2>&1; then
  META=$(python3 - "$CONFIG" "$ALLOW_LAN_LISTEN" <<'PY'
import sys
try:
    import yaml
except ImportError:
    sys.exit(2)

cfg_path = sys.argv[1]
allow_lan_listen = sys.argv[2] == "1"
with open(cfg_path, encoding="utf-8") as f:
    cfg = yaml.safe_load(f) or {}

if cfg.get("allow-lan", False) is True:
    print("ERROR: allow-lan 为 true，存在局域网无控暴露风险，请保持 false", file=sys.stderr)
    sys.exit(1)

listeners = cfg.get("listeners") or []
if not listeners:
    print("ERROR: 配置中未找到任何 listeners", file=sys.stderr)
    sys.exit(1)

global_auth = bool(cfg.get("authentication"))
ports = []
listen_addrs = set()
for idx, item in enumerate(listeners, 1):
    if not isinstance(item, dict):
        print(f"ERROR: 第 {idx} 个 listener 格式无效", file=sys.stderr)
        sys.exit(1)
    listen = str(item.get("listen", "")).strip()
    if not listen or listen in ("0.0.0.0", "::", "[::]", "*"):
        print(f"ERROR: listener #{idx} ({item.get('name', '?')}) 禁止使用通配监听 '{listen}'", file=sys.stderr)
        sys.exit(1)
    if listen != "127.0.0.1":
        if not allow_lan_listen:
            print(
                f"ERROR: listener #{idx} ({item.get('name', '?')}) 的 listen='{listen}' 不是 127.0.0.1；"
                "如确需局域网代理盒模式请设 ALLOW_LAN_LISTEN=1 并启用鉴权",
                file=sys.stderr,
            )
            sys.exit(1)
        users = item.get("users")
        has_auth = bool(users) if users is not None else global_auth
        if not has_auth:
            print(f"ERROR: listener #{idx} 监听局域网地址 '{listen}' 但未配置 users/authentication 鉴权，拒绝启动", file=sys.stderr)
            sys.exit(1)
    port = item.get("port")
    if not isinstance(port, int) or not (1024 <= port <= 65535):
        print(f"ERROR: listener #{idx} 端口无效：{port}", file=sys.stderr)
        sys.exit(1)
    ports.append(str(port))
    listen_addrs.add(listen)

print("|".join(sorted(listen_addrs)))
print(" ".join(sorted(set(ports), key=int)))
PY
  ) || rc=$?
  rc="${rc:-0}"
  if [ "$rc" -eq 1 ]; then
    exit 1
  elif [ "$rc" -eq 0 ]; then
    EXPECTED_LISTEN=$(echo "$META" | sed -n '1p')
    PORTS_RAW=$(echo "$META" | sed -n '2p')
  fi
fi

# 回退校验（当缺少 PyYAML 时）
if [ -z "$PORTS_RAW" ]; then
  if grep -qE '^[[:space:]]*allow-lan:[[:space:]]*true([[:space:]]|#|$)' "$CONFIG"; then
    echo "错误：配置中 allow-lan 为 true，拒绝启动。" >&2
    exit 1
  fi
  listen_lines=$(grep -E '^[[:space:]]+listen:' "$CONFIG" || true)
  if [ -z "$listen_lines" ]; then
    echo "错误：配置中未找到任何 listen 字段，拒绝启动。" >&2
    exit 1
  fi
  if echo "$listen_lines" | grep -vqE '^[[:space:]]+listen:[[:space:]]*["'\'']?127\.0\.0\.1["'\'']?([[:space:]]|#|$)'; then
    echo "错误：配置中存在非 127.0.0.1 的 listen，请先修正。" >&2
    exit 1
  fi
  PORTS_RAW=$(seq "$PORT_START" "$PORT_END" | tr '\n' ' ')
fi

read -r -a PORTS <<< "$PORTS_RAW"
port_regex=":($(IFS='|'; echo "${PORTS[*]}"))$"

find_running_pids() {
  local pid
  if [ -f "$PID_FILE" ]; then
    pid=$(tr -dc '0-9' < "$PID_FILE" 2>/dev/null || true)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      if [ -r "/proc/$pid/cmdline" ] && tr '\0' ' ' < "/proc/$pid/cmdline" | grep -Fq -- "$CONFIG"; then
        echo "$pid"
        return 0
      fi
    fi
  fi
  pgrep -af mihomo 2>/dev/null \
    | awk -v cfg="$CONFIG" -v self="$$" -v parent="$PPID" '
        $1 != self && $1 != parent && index($0, cfg) > 0 { print $1 }
      ' || true
}

existing_pids=$(find_running_pids)
if [ -n "$existing_pids" ]; then
  echo "mihomo 已在运行（$PROXY_DIR）：pid $(echo "$existing_pids" | tr '\n' ' ')"
  exit 0
fi

# 检查目标端口是否被其他进程占用（只看 Local Address 列）
if command -v ss >/dev/null 2>&1; then
  busy=$(ss -ltn | awk 'NR>1 {print $4}' | grep -E "$port_regex" || true)
  if [ -n "$busy" ]; then
    echo "错误：以下端口已被其他进程占用（可能是另一份 mihomo 实例），拒绝启动：" >&2
    echo "$busy" | sed 's/^/  /' >&2
    exit 1
  fi
fi

mkdir -p "$PROXY_DIR"
nohup "$MIHOMO_BIN" -d "$PROXY_DIR" -f "$CONFIG" > "$LOG" 2>&1 &
new_pid=$!
echo "$new_pid" > "$PID_FILE"

# 等待最多 5 秒，确认进程存活且端口实际开始监听
ready=0
for _ in 1 2 3 4 5; do
  sleep 1
  if ! kill -0 "$new_pid" 2>/dev/null; then
    break
  fi
  if command -v ss >/dev/null 2>&1; then
    bound_count=$(ss -ltn | awk 'NR>1 {print $4}' | grep -cE "$port_regex" || true)
    if [ "$bound_count" -ge "${#PORTS[@]}" ]; then
      ready=1
      break
    fi
  else
    ready=1
    break
  fi
done

if ! kill -0 "$new_pid" 2>/dev/null; then
  rm -f "$PID_FILE"
  echo "错误：mihomo 启动失败，请检查日志：$LOG" >&2
  tail -n 20 "$LOG" >&2 || true
  exit 1
fi

echo "mihomo 已启动：pid $new_pid（配置：$CONFIG）"

if command -v ss >/dev/null 2>&1; then
  locals=$(ss -ltn | awk 'NR>1 {print $4}' | grep -E "$port_regex" || true)
  if [ -z "$locals" ]; then
    echo "警告：未检测到任何目标端口监听（预期 ${#PORTS[@]} 个），请检查日志：$LOG" >&2
    exit 1
  fi
  allowed_regex="^(${EXPECTED_LISTEN//./\\.}):"
  non_local=$(echo "$locals" | grep -vE "$allowed_regex" || true)
  if [ -n "$non_local" ]; then
    echo "错误：发现超出预期监听地址（期望 $EXPECTED_LISTEN）的端口，请立即排查：" >&2
    echo "$non_local" | sed 's/^/  /' >&2
    exit 1
  fi
  actual_count=$(echo "$locals" | wc -l | tr -d ' ')
  echo "监听检查通过：$actual_count / ${#PORTS[@]} 个端口全部仅绑定 $EXPECTED_LISTEN"
  echo "$locals" | sort -t: -k2,2n | sed 's/^/  /'
  if [ "$ready" -eq 0 ]; then
    echo "提示：部分端口尚未完全就绪，请稍候检查 ss -ltn 或 $LOG" >&2
  fi
fi
