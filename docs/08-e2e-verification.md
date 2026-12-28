# 08 — 端到端出口与防泄露验证

目标：确认每个 Profile 均可在 **AdsPower 原生桌面 App** 中顺利启动，浏览器流量严格走对应本地 SOCKS5 端口，且无 IP / WebRTC / 时区泄露。

## 8.1 启动前前置核验

```bash
# 1. 确认 mihomo 正在运行且全部监听 127.0.0.1
pgrep -af mihomo
ss -ltn | grep -E '127\.0\.0\.1:20[0-9]{3}'

# 2. 单独复测目标端口的出口地区
curl -sS --socks5-hostname 127.0.0.1:20001 --max-time 20 https://ipinfo.io/json | grep -E '"(country|city|timezone)"'
curl -sS --socks5-hostname 127.0.0.1:20002 --max-time 20 https://ipinfo.io/json | grep -E '"(country|city|timezone)"'

# 3. 确认 SunBrowser 内核可执行
ls -lh ~/.config/adspower_global/cwd_global/chrome_*/SunBrowser
```

## 8.2 在原生 App 中逐个验证 Profile

1. 确认当前窗口为原生桌面 App（标题含 `AdsPower Browser | 8.12.17 | 2.9.2.0`，无网页地址栏）。
2. 进入 **Profiles**，点击目标 Profile 的 **Open**。
3. 等待 SunBrowser 窗口正常弹出（如出现 `lost or damaged`，请转至 `docs/07-kernel-repair.md`，**严禁点击 Reset**）。
4. 在打开的浏览器中访问 `https://ipinfo.io/json`，核对以下 4 项：
   - `country` 与 Profile 名称中的 `REGION` 及第 8.1 节实测一致；
   - `city` / `org` 符合预期代理线路（**绝不能显示宿主机直连出口所在国家/机房**）；
   - `timezone` 与浏览器系统时区一致（可在开发者工具 Console 执行 `Intl.DateTimeFormat().resolvedOptions().timeZone` 核对）；
   - 如需深度体检，可打开 `https://browserleaks.com/webrtc`、`https://browserleaks.com/dns` 或 Net.Coffee 等检测站，重点核对三项：
     1. 无宿主机真实 IP 与本机 DNS 泄露；
     2. 访问双栈站点时出口未从住宅 IPv4 漂移为异地机房 IPv6（若漂移见 `docs/11-ip-and-fingerprint-audit.md`）；
     3. `WebGL` 渲染器正常输出（不显示「不支持」），避免暴露无头容器特征。
5. 验证完成后关闭该 Profile 窗口，再测试下一个 Profile。

## 8.3 查看本地启动日志核验

```bash
grep -E 'Open status|启动浏览器|check proxy' ~/.config/adspower_global/cwd_global/log/log.$(date +%F).log | tail -30
```

正常启动日志特征：
```text
[Open queue start]: <profile_id>
getbrowserpath: chrome 158
check proxy, id： <profile_id>, proxy_soft: other, use time: ...
启动浏览器: ~/.config/adspower_global/cwd_global/chrome_158/SunBrowser
[Open status]: <profile_id>_success
```

## 8.4 验收通过标准

- Profile 秒开，无 `lost or damaged` 弹窗；
- `ipinfo.io/json` 正常返回，国家码与绑定端口完全一致；
- 出口不是宿主机直连 IP，WebRTC 与时区无明显冲突；
- 对外留档或分享记录中不包含任何真实出口 IP 与账号邮箱。
