#!/usr/bin/env bash
# run_proxy_pipeline.sh — 一键流水线：生成多端口配置 → 启动/重载 mihomo → 并发测速 → 生成 AdsPower 导入文件与报告。
#
# 环境变量：
#   PROXY_DIR       工作目录，默认 $HOME/adspower-proxies
#   MIHOMO_BIN      mihomo 可执行文件，默认自动查找 PATH 或 $HOME/.local/bin/mihomo
#   PORT_START      未使用 tier1.txt 时的起始端口，默认 20001
#   REGENERATE      设为 1 时强制重新生成配置并重启 mihomo（默认 0）
#   DEDUP_SERVER    设为 1 且无 tier1.txt 时，按 server:port 自动去重（默认 0）
#   FORCE_IPV4      设为 1 时为节点写入 ip-version: ipv4，缓解双栈 IPv6 机房漂移（默认 0）
#   INCLUDE_REGEX   可选：仅保留匹配正则的节点（无 tier1.txt 时生效）
#   EXCLUDE_REGEX   可选：排除匹配正则的节点（无 tier1.txt 时生效）
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PROXY_DIR="${PROXY_DIR:-$HOME/adspower-proxies}"
DEFAULT_BIN="$(command -v mihomo 2>/dev/null || echo "$HOME/.local/bin/mihomo")"
export MIHOMO_BIN="${MIHOMO_BIN:-$DEFAULT_BIN}"
export CONFIG="${CONFIG:-$PROXY_DIR/mihomo_multiport.yaml}"
PORT_START="${PORT_START:-20001}"
REGENERATE="${REGENERATE:-0}"
DEDUP_SERVER="${DEDUP_SERVER:-0}"
FORCE_IPV4="${FORCE_IPV4:-0}"

regenerated=0

echo "== 1. 准备多端口配置 =="
if [ "$REGENERATE" = "1" ] || [ ! -f "$CONFIG" ]; then
  [ -f "$PROXY_DIR/tier1.yaml" ] || { echo "错误：找不到节点文件 $PROXY_DIR/tier1.yaml" >&2; exit 1; }
  cmd=(python3 "$HERE/make_multiport.py" --src "$PROXY_DIR/tier1.yaml" --out "$CONFIG" --map-out "$PROXY_DIR/port-map.tsv")
  [ "$FORCE_IPV4" = "1" ] && cmd+=(--force-ipv4)
  if [ -f "$PROXY_DIR/tier1.txt" ]; then
    cmd+=(--tier1-txt "$PROXY_DIR/tier1.txt")
  else
    cmd+=(--start-port "$PORT_START")
    [ "$DEDUP_SERVER" = "1" ] && cmd+=(--dedup-server)
    [ -n "${INCLUDE_REGEX:-}" ] && cmd+=(--include-regex "$INCLUDE_REGEX")
    [ -n "${EXCLUDE_REGEX:-}" ] && cmd+=(--exclude-regex "$EXCLUDE_REGEX")
  fi
  "${cmd[@]}"
  regenerated=1
else
  echo "复用已有配置：$CONFIG（如需重新生成并重载，请设置 REGENERATE=1）"
fi

echo "== 2. 启动 mihomo =="
if [ "$regenerated" = "1" ]; then
  bash "$HERE/stop.sh" || true
fi
bash "$HERE/start.sh"

echo "== 3. 并发测试本地端口 =="
bash "$HERE/test_ports.sh" > /dev/null

echo "== 4. 生成 AdsPower 导入文件与测试报告 =="
python3 "$HERE/make_import.py" --dir "$PROXY_DIR"

echo "== 全部完成 =="
echo "  导入文件：$PROXY_DIR/adspower-import.txt"
echo "  测试报告：$PROXY_DIR/test-results.md"
echo "下一步：在 AdsPower 原生 App 的 Proxies > Add proxy 中粘贴 adspower-import.txt。"
