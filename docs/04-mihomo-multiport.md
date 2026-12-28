# 04 — mihomo 本地多端口配置、安全启动与持久化托管

## 4.1 架构与安全设计

- **一节点一端口**：每个 `listener` 使用 `type: mixed`（同时支持 HTTP 与 SOCKS5），通过 `proxy: <节点名>` 固定路由到指定上游节点，彻底避免多 Profile 串 IP。
- **仅回环监听**：强制 `allow-lan: false` 且每条 `listener` 必须显式设置 `listen: 127.0.0.1`，杜绝无认证代理暴露到局域网/公网。
- **Fail-Closed 熔断兜底**：默认 `rules` 设为 `MATCH,REJECT`。在 mihomo 中，绑定了 `proxy:` 的 listener 会直接走指定上游；一旦某条规则或手工编辑漏写 `proxy:`，流量会被直接拒绝而不是走 `DIRECT` 静默暴露本机真实 IP。

## 4.2 生成多端口配置

```bash
# 方式 1：结合 tier1.txt（按清单中的固定端口与去重结果生成）
python3 scripts/make_multiport.py \
  --src ~/adspower-proxies/tier1.yaml \
  --tier1-txt ~/adspower-proxies/tier1.txt \
  --out ~/adspower-proxies/mihomo_multiport.yaml \
  --map-out ~/adspower-proxies/port-map.tsv

# 方式 2：仅提供 tier1.yaml（从 20001 起自动分配，支持按 server:port 去重与正则过滤）
python3 scripts/make_multiport.py \
  --src ~/adspower-proxies/tier1.yaml \
  --out ~/adspower-proxies/mihomo_multiport.yaml \
  --start-port 20001 \
  --dedup-server \
  --exclude-regex '剩余流量|套餐到期|官网' \
  --map-out ~/adspower-proxies/port-map.tsv
```

脚本特性：
- 自动校验端口范围（1024–65535）、重复端口、重复节点名；
- 自动根据节点名推断国家/地区代码（HK / TW / JP / KR / SG / US / UK / DE / MY / PH 等）并写入 `port-map.tsv`；
- 原子写入输出文件并设为 `0600` 权限，终端仅打印 `port / region / node`，不输出任何凭据。

脱敏配置示例见 `templates/mihomo_multiport.example.yaml`。

## 4.3 启动前安全核查（不泄露凭据）

```bash
CFG=~/adspower-proxies/mihomo_multiport.yaml
grep -nE '^(allow-lan|mode|ipv6|log-level):' "$CFG"
grep -nE '^[[:space:]]+(name|type|port|listen|proxy):' "$CFG"
chmod 600 "$CFG"
```

## 4.4 方式 A：使用脚本快速启动与停止

```bash
# 启动（如 mihomo 不在 PATH，可加 MIHOMO_BIN=/path/to/mihomo）
PROXY_DIR=~/adspower-proxies bash scripts/start.sh

# 停止（仅精准停止当前 PROXY_DIR/CONFIG 对应的实例）
PROXY_DIR=~/adspower-proxies bash scripts/stop.sh
```

`start.sh` 内置多重防护：
1. 启动前严格解析 YAML（含无 PyYAML 回退），若 `allow-lan: true` 或任一 listener 未严格设置 `listen: 127.0.0.1`，直接拒绝启动；
2. 自动从配置提取实际监听端口列表，检查是否与其他进程存在端口冲突；
3. 写入 `$PROXY_DIR/mihomo.pid`，启动后轮询确认进程存活且实际监听端口全部绑定在 `127.0.0.1`（避免假阳性）。

## 4.5 方式 B：systemd 用户级持久化托管（推荐长期运行）

如果长期在同一台 Linux 机器使用 AdsPower，建议用 `systemd --user` 托管 mihomo，替代 `nohup` 裸跑，实现崩溃自动拉起与开机自启：

```bash
mkdir -p ~/.config/systemd/user
cp templates/mihomo-adspower.service.example ~/.config/systemd/user/mihomo-adspower.service
# 按需修改 ExecStart 中的 mihomo 路径和配置路径
systemctl --user daemon-reload
systemctl --user enable --now mihomo-adspower.service
systemctl --user status mihomo-adspower.service

# 如需注销桌面/断开 SSH 后仍保持后台运行：
loginctl enable-linger "$USER"
```

> 注意：不要同时运行 `start.sh` 和 `systemd --user` 服务，避免两份 mihomo 抢占同一批端口。

## 4.6 确认运行状态与监听地址

```bash
pgrep -af mihomo
ss -ltnp | grep -E ':20[0-9]{3}\b'
grep -E 'listening|error|fatal' ~/adspower-proxies/mihomo.log | tail -30
```

期望输出：所有端口的 Local Address 均为 `127.0.0.1:200xx`，日志可见：

```text
Mixed(http+socks)[port-20001] proxy listening at: 127.0.0.1:20001
```
