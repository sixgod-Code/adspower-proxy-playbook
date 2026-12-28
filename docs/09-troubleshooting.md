# 09 — 高频故障排查速查表

| 故障现象 | 常见原因 | 排查命令 / 方法 | 解决方案 |
|---|---|---|---|
| 打开 Profile 提示 `"The profile may be lost or damaged, please try to reset and reopen it"` | SunBrowser 内核未安装或损坏 | `bash scripts/repair_kernel.sh --check`；`grep 解压浏览器 ~/.config/adspower_global/logs/main.log` | **严禁点击 Reset！** 运行 `bash scripts/repair_kernel.sh` 无损修复 |
| 日志报 `解压浏览器:Error: end of central directory record signature not found` | AdsPower 8.12.17 Linux 包内置 `chrome.zip` 被截断 | `bash scripts/repair_kernel.sh --check`（自动离线校验 `app.asar`） | 从官方源下载完整内核包覆盖解压（`docs/07-kernel-repair.md`） |
| 日志显示内核下载 `__100`，但 `chrome_<ver>` 下仍无 `SunBrowser` | 在线分片下载缺片未合并 | `ls -lh ~/.config/adspower_global/cwd_global/source/.browser/` | 运行 `bash scripts/repair_kernel.sh` 下载完整 zip 并解压 |
| 点击 Reset 后故障反复出现 | Reset 删除了 `chrome_<ver>` 并再次解压损坏的内置包 | 查看 `main.log` 中的 `删除浏览器文件夹` 记录 | 停止点击 Reset，重新运行 `scripts/repair_kernel.sh` |
| 点击 Open 提示 `Open a browser function requires the use of software in AdsPower` | 当前操作的是浏览器 Web 版 `app.adspower.com` | 检查窗口是否有浏览器地址栏 | 切换回 Linux 原生桌面 App |
| `start.sh` 拒绝启动并报端口被占用 | 已有另一份 mihomo 或 systemd 服务占用了目标端口 | `pgrep -af mihomo`；`ss -ltnp \| grep -E ':20[0-9]{3}'` | 只保留一份实例运行，或调整 `--start-port` |
| `start.sh` 拒绝启动并报 `listen` 非 `127.0.0.1` 或 `allow-lan: true` | 配置文件存在暴露风险 | `grep -nE 'allow-lan\|listen:' ~/adspower-proxies/mihomo_multiport.yaml` | 改回 `allow-lan: false` 与 `listen: 127.0.0.1`，或重新用 `make_multiport.py` 生成 |
| 所有端口 `curl` 均报 `Connection refused` | mihomo 未运行或异常退出 | `pgrep -af mihomo`；`tail -30 ~/adspower-proxies/mihomo.log` | 运行 `scripts/start.sh` 或排查 `mihomo.log` 配置语法错误 |
| 个别端口 SOCKS5 握手成功，但 TLS 报 `unexpected eof` / `curl rc=52` 或 `35` | 上游代理节点失活或被阻断 | `curl -v --socks5-hostname 127.0.0.1:PORT https://api.ipify.org` | 更换可用备用端口，更新上游节点配置并加 `REGENERATE=1` 重跑流水线 |
| 端口可用，但实测国家码与清单不一致 | 上游节点出口变更或 listener 绑定错节点 | 对比 `test-results.md` 备注与 `port-map.tsv` | 核对对应端口的 `proxy:` 字段或更换目标地区节点 |
| Profile 打开后显示宿主机直连 IP | Profile 未绑定代理、绑错端口或系统代理未生效 | 检查 Profile 代理设置；确认 `mihomo_multiport.yaml` 兜底为 `MATCH,REJECT` | 重新绑定 `Socks5 127.0.0.1:PORT` 并确认 mihomo 运行 |
| AdsPower 界面 Check proxy 失败 | 代理类型选错（应为 Socks5）、端口填错或 mihomo 未运行 | 本地用 `curl --socks5-hostname` 验证同一端口 | 修正为 `Socks5`、`127.0.0.1` 和正确端口 |
| Local API `127.0.0.1:50325` 无法连接或 `20725` 返回 `401 Unauthorized` | 8.12.17 内部服务监听在 `20725` 且需授权 / Free 套餐未开放 | `ss -ltnp \| grep -i adspower` | 不绕过 401，直接使用原生 GUI 操作 |
| 启动日志有 dbus 或 GPU 报错 | 无头桌面环境缺少 dbus 或显卡驱动差异 | 观察窗口是否正常渲染 | dbus 报错一般可忽略；若 GPU 崩溃闪退，启动命令增加 `--disable-gpu` |
| `ipinfo.io` 显示住宅 IPv4，但访问双栈站变成异地机房 IPv6 | 远端代理节点双栈优先 IPv6，或上游对 AI/特定域名做了机房 IPv6 解锁分流 | 在浏览器中用双栈检测页核对出口 IP 与 ASN | 尝试 `REGENERATE=1 FORCE_IPV4=1` 强制 `ip-version: ipv4` 复测；若属上游 SNI 强制分流则更换纯 IPv4 住宅节点（详见 `docs/11-ip-and-fingerprint-audit.md`） |
| 指纹检测页显示 WebGL 渲染器/指纹「不支持」 | 无头 Linux 环境缺少图形库，或 AdsPower 传入了冲突的 `--disable-gpu` 覆盖了 SwiftShader | `pgrep -af SunBrowser`；检查 `libvk_swiftshader.so` 依赖 | 补齐 `libegl1/libgles2/libvulkan1` 排查软渲染，或将 AdsPower 迁至带真实 GPU 的桌面系统；清理无效启动参数（详见 `docs/11-ip-and-fingerprint-audit.md`） |

## 常用一键诊断命令

```bash
# 查看进程与监听端口
pgrep -af mihomo
pgrep -af adspower_global | grep -v -- '--type'
ss -ltnp | grep -E ':20[0-9]{3}\b|:50325|:20725'

# 检查磁盘空间
df -h ~ ~/.config/adspower_global

# 查看最新日志
tail -50 ~/.config/adspower_global/logs/main.log
tail -50 ~/.config/adspower_global/cwd_global/log/log.$(date +%F).log
tail -50 ~/adspower-proxies/mihomo.log
```
