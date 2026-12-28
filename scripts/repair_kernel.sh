#!/usr/bin/env bash
# repair_kernel.sh — 修复 Linux 版 AdsPower 打开 profile 报错 "The profile may be lost or damaged"：
# 离线检测内置 chrome.zip 是否截断，从官方源下载完整 SunBrowser kernel zip，
# 经大小/MD5/zip 完整性校验后无损解压到 chrome_<kernel>，保留版本标记文件并写入缓存目录。
#
# 用法：
#   bash repair_kernel.sh --check                 只检查状态（健康返回 0，需修复返回 1）
#   bash repair_kernel.sh                         自动推断 kernel 版本和官方 URL 并修复
#   bash repair_kernel.sh --kernel 158 --url URL  指定版本与下载地址
#   bash repair_kernel.sh --kernel 158 --zip FILE 使用已下载的本地完整 zip
#
# 环境变量：
#   ADS_HOME   AdsPower 配置目录，默认 $HOME/.config/adspower_global
#   WORK_DIR   下载和临时解压目录，默认 $HOME/.cache/adspower-kernel
#   APP_ASAR   app.asar 路径，默认 "/opt/AdsPower Global/resources/app.asar"
#
# 警告：切勿在 AdsPower 界面中点击 Reset，Reset 会删掉 chrome_<kernel> 并重新解压损坏的内置包。
set -euo pipefail

ADS_HOME="${ADS_HOME:-$HOME/.config/adspower_global}"
CWD="$ADS_HOME/cwd_global"
CACHE="$CWD/source/.browser"
WORK_DIR="${WORK_DIR:-$HOME/.cache/adspower-kernel}"
APP_ASAR="${APP_ASAR:-/opt/AdsPower Global/resources/app.asar}"

CHECK_ONLY=0
KERNEL=""
URL=""
ZIP=""

require_arg() {
  if [ "$2" -lt 2 ]; then
    echo "错误：选项 $1 缺少参数值" >&2
    exit 2
  fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    --check) CHECK_ONLY=1 ;;
    --kernel) require_arg "$1" "$#"; KERNEL="$2"; shift ;;
    --url) require_arg "$1" "$#"; URL="$2"; shift ;;
    --zip) require_arg "$1" "$#"; ZIP="$2"; shift ;;
    -h|--help) sed -n '2,18p' "$0"; exit 0 ;;
    *) echo "错误：未知参数 $1（使用 -h 查看帮助）" >&2; exit 2 ;;
  esac
  shift
done

log() { echo "[repair_kernel] $*"; }

# 零依赖离线检查 app.asar 内置 chrome.zip 是否存在 ZIP EOCD 签名（不联网下载 npm 包）
check_asar_chrome_zip() {
  local asar_path="$1"
  command -v python3 >/dev/null 2>&1 || return 0
  python3 - "$asar_path" <<'PY'
import json, struct, sys

asar = sys.argv[1]
try:
    with open(asar, "rb") as f:
        header_info = f.read(16)
        if len(header_info) < 16:
            sys.exit(0)
        # Electron ASAR header: [pickle_len, header_size, header_pickle_len, json_len]
        _, header_size, _, json_len = struct.unpack("<IIII", header_info)
        data_offset = 8 + header_size
        meta = json.loads(f.read(json_len).decode("utf-8"))

        node = meta
        for part in ("dist", "static", "browser", "linux", "chrome.zip"):
            node = (node.get("files") or {}).get(part)
            if not node:
                print("[repair_kernel] app.asar 中未找到内置 dist/static/browser/linux/chrome.zip（跳过）")
                sys.exit(0)

        size = int(node["size"])
        offset = data_offset + int(node["offset"])
        tail_len = min(size, 65557)
        f.seek(offset + size - tail_len)
        tail = f.read(tail_len)
        if b"PK\x05\x06" in tail:
            print(f"[repair_kernel] 内置 chrome.zip（{size} 字节）包含有效 ZIP EOCD 尾部签名")
        else:
            print(f"[repair_kernel] 内置 chrome.zip（{size} 字节）缺少 ZIP EOCD 签名，已确认被截断/损坏！")
except Exception as exc:
    print(f"[repair_kernel] 离线检查 app.asar 失败（已跳过）：{exc}")
PY
}

# ---------- 1. 推断 kernel 版本（优先选最高版本号） ----------
if [ -z "$KERNEL" ]; then
  ver=$(find "$CWD" -maxdepth 1 -mindepth 1 -type d -name 'chrome_*' 2>/dev/null \
    | sed 's|.*/chrome_||' \
    | grep -E '^[0-9]+$' \
    | sort -n \
    | tail -1 || true)
  KERNEL="$ver"
fi
if [ -z "$KERNEL" ] && [ -d "$CACHE" ]; then
  KERNEL=$(find "$CACHE" -maxdepth 1 -type f -name 'SunBrowser-linux-*.zip' 2>/dev/null \
    | sed -nE 's|.*SunBrowser-linux-([0-9]+)-.*|\1|p' \
    | sort -n \
    | tail -1 || true)
fi
if [ -z "$KERNEL" ]; then
  echo "错误：无法自动推断 kernel 版本，请通过 --kernel 指定（例如 --kernel 158）" >&2
  exit 1
fi
KDIR="$CWD/chrome_$KERNEL"
log "目标 kernel = $KERNEL，安装目录 = $KDIR"

# ---------- 2. 检查当前状态 ----------
NEED_FIX=0
if [ -x "$KDIR/SunBrowser" ]; then
  log "OK：$KDIR/SunBrowser 存在且可执行"
else
  log "异常：$KDIR/SunBrowser 不存在或不可执行"
  NEED_FIX=1
fi
for m in update_version_key "browser_key_$KERNEL"; do
  [ -f "$KDIR/$m" ] && log "标记文件存在：$m" || log "标记文件缺失：$m"
done

if [ -f "$APP_ASAR" ]; then
  check_asar_chrome_zip "$APP_ASAR"
fi

if [ -d "$CACHE" ]; then
  log "下载缓存目录（$CACHE）："
  ls -lh "$CACHE" 2>/dev/null | sed 's/^/    /' || true
fi
if [ -d "$CWD" ]; then
  df -h "$CWD" | tail -1 | sed 's/^/    磁盘可用：/'
fi

if [ "$CHECK_ONLY" = "1" ]; then
  if [ "$NEED_FIX" = "1" ]; then
    log "结论：需要修复（请去掉 --check 运行本脚本）"
    exit 1
  else
    log "结论：kernel 状态正常"
    exit 0
  fi
fi

if [ "$NEED_FIX" = "0" ] && [ -z "$ZIP" ] && [ -z "$URL" ]; then
  log "kernel 已就位，无需修复（如需强制重装，请显式指定 --zip 或 --url）"
  exit 0
fi

# 检查基础依赖与运行中进程
for bin in curl unzip; do
  command -v "$bin" >/dev/null 2>&1 || { echo "错误：缺少依赖命令 $bin" >&2; exit 1; }
done
if pgrep -f "$KDIR/SunBrowser" >/dev/null 2>&1; then
  echo "错误：检测到 $KDIR/SunBrowser 正在运行，请先关闭所有已打开的 AdsPower profile 浏览器窗口后再修复。" >&2
  exit 1
fi

mkdir -p "$WORK_DIR"

# ---------- 3. 确定完整 zip（严格排除 *_pointer_* 分片缓存） ----------
if [ -z "$ZIP" ]; then
  if [ -z "$URL" ] && [ -d "$CACHE" ]; then
    while IFS= read -r cand; do
      [ -n "$cand" ] || continue
      if unzip -tq "$cand" >/dev/null 2>&1; then
        log "复用缓存中校验通过的完整 zip：$cand"
        ZIP="$cand"
        break
      fi
    done < <(find "$CACHE" -maxdepth 1 -type f -regextype posix-extended \
      -regex ".*/SunBrowser-linux-${KERNEL}-[0-9]{8}\.zip" 2>/dev/null | sort -r || true)
  fi

  if [ -z "$ZIP" ]; then
    if [ -z "$URL" ]; then
      URL=$(grep -rhoaE "https?://[A-Za-z0-9._/-]*SunBrowser-linux-${KERNEL}-[0-9]{8}\.zip" "$ADS_HOME" 2>/dev/null | sort -u | tail -1 || true)
    fi
    if [ -z "$URL" ] && [ -d "$CACHE" ]; then
      date_tag=$(find "$CACHE" -maxdepth 1 -type f -name "SunBrowser-linux-${KERNEL}-*" 2>/dev/null \
        | sed -nE "s|.*SunBrowser-linux-${KERNEL}-([0-9]{8})\.zip.*|\1|p" \
        | sort -u \
        | tail -1 || true)
      if [ -n "$date_tag" ]; then
        URL="https://version-v2.adspower.net/software/browsers/chrome/${date_tag}/SunBrowser-linux-${KERNEL}-${date_tag}.zip"
      fi
    fi
    [ -n "$URL" ] || { echo "错误：无法自动推断官方下载 URL，请通过 --url 指定" >&2; exit 1; }
    log "官方下载 URL：$URL"

    headers=$(curl -sSIL --max-time 30 "$URL" || true)
    exp_len=$(echo "$headers" | awk 'tolower($1)=="content-length:" {gsub("\r",""); val=$2} END{print val}')
    exp_md5=$(echo "$headers" | awk 'tolower($1)=="content-md5:" {gsub("\r",""); val=$2} END{print val}')

    ZIP="$WORK_DIR/$(basename "$URL")"
    PART="$ZIP.part"
    rm -f "$PART"
    log "开始下载到临时文件：$PART"
    curl -sSL --fail --max-time 1800 -o "$PART" "$URL"

    got_len=$(stat -c %s "$PART" 2>/dev/null || wc -c < "$PART" | tr -d ' ')
    if [ -n "$exp_len" ] && [ "$exp_len" != "$got_len" ]; then
      rm -f "$PART"
      echo "错误：文件大小不一致（期望 $exp_len，实际 $got_len），下载可能被截断" >&2
      exit 1
    fi
    if [ -n "$exp_md5" ] && command -v openssl >/dev/null 2>&1; then
      got_md5=$(openssl md5 -binary "$PART" | base64)
      if [ "$exp_md5" != "$got_md5" ]; then
        rm -f "$PART"
        echo "错误：MD5 校验失败（期望 $exp_md5，实际 $got_md5）" >&2
        exit 1
      fi
      log "MD5 校验通过"
    else
      log "跳过 MD5 校验（服务器未返回 content-md5 或系统缺少 openssl）"
    fi

    unzip -tq "$PART" || { rm -f "$PART"; echo "错误：下载的 zip 完整性校验失败" >&2; exit 1; }
    mv -f "$PART" "$ZIP"
  fi
fi

[ -f "$ZIP" ] || { echo "错误：指定的 zip 文件不存在：$ZIP" >&2; exit 1; }
log "校验 zip 完整性：$ZIP"
unzip -tq "$ZIP" || { echo "错误：unzip -t 失败，压缩包已损坏" >&2; exit 1; }

# ---------- 4. 解压并无损安装（保留标记文件） ----------
EXTRACT="$WORK_DIR/extract-$KERNEL"
rm -rf "$EXTRACT"
mkdir -p "$EXTRACT"
unzip -q "$ZIP" -d "$EXTRACT"

SRC="$EXTRACT"
if [ ! -f "$SRC/SunBrowser" ]; then
  inner=$(find "$EXTRACT" -maxdepth 2 -name SunBrowser -type f | head -1 || true)
  [ -n "$inner" ] || { echo "错误：解压结果中未找到 SunBrowser 可执行文件" >&2; exit 1; }
  SRC=$(dirname "$inner")
fi

if command -v file >/dev/null 2>&1; then
  file "$SRC/SunBrowser" | grep -q 'ELF .* x86-64' || log "警告：SunBrowser 不是 x86-64 ELF，请确认系统架构匹配"
fi

mkdir -p "$KDIR"
cp -a "$SRC"/. "$KDIR"/
chmod +x "$KDIR/SunBrowser"

mkdir -p "$CACHE"
dest="$CACHE/$(basename "$ZIP")"
if [ "$(readlink -f "$ZIP" 2>/dev/null || echo "$ZIP")" != "$(readlink -f "$dest" 2>/dev/null || echo none)" ]; then
  cp -p "$ZIP" "$dest"
fi

if [ -x "$KDIR/SunBrowser" ]; then
  log "修复完成：$KDIR/SunBrowser 已就位"
  for m in update_version_key "browser_key_$KERNEL"; do
    [ -f "$KDIR/$m" ] && log "标记文件已保留：$m" || log "提示：未检测到标记文件 $m（如首次安装可正常打开后由 App 生成）"
  done
  log "完整压缩包已写入缓存：$dest"
  log "现在可以直接在 AdsPower 原生 App 中重新点击 Open，无需重启 App，切勿点击 Reset。"
else
  echo "错误：安装后仍未找到可执行的 SunBrowser" >&2
  exit 1
fi
