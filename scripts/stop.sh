#!/usr/bin/env bash
# stop.sh — 仅停止当前 PROXY_DIR / CONFIG 对应的 mihomo 实例。
# 环境变量：
#   PROXY_DIR  默认 $HOME/adspower-proxies
#   CONFIG     默认 $PROXY_DIR/mihomo_multiport.yaml
#   PID_FILE   默认 $PROXY_DIR/mihomo.pid
set -euo pipefail

PROXY_DIR="${PROXY_DIR:-$HOME/adspower-proxies}"
CONFIG="${CONFIG:-$PROXY_DIR/mihomo_multiport.yaml}"
PID_FILE="${PID_FILE:-$PROXY_DIR/mihomo.pid}"

collect_pids() {
  local pid
  if [ -f "$PID_FILE" ]; then
    pid=$(tr -dc '0-9' < "$PID_FILE" 2>/dev/null || true)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      if [ ! -r "/proc/$pid/cmdline" ] || tr '\0' ' ' < "/proc/$pid/cmdline" | grep -Fq -- "$CONFIG"; then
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

pids=$(collect_pids)
if [ -z "$pids" ]; then
  rm -f "$PID_FILE"
  echo "没有找到 $PROXY_DIR 对应的 mihomo 进程"
  exit 0
fi

echo "正在停止 mihomo：$pids"
# shellcheck disable=SC2086
kill -TERM $pids 2>/dev/null || true

for _ in 1 2 3 4 5; do
  sleep 1
  if [ -z "$(collect_pids)" ]; then
    rm -f "$PID_FILE"
    echo "已停止"
    exit 0
  fi
done

echo "进程仍在运行，请手动检查：pgrep -af mihomo" >&2
exit 1
