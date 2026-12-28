# 10 — 安全红线与交付检查清单

## 10.1 核心安全红线

1. **零凭据泄露**：严禁将账号密码、邮箱、恢复短语、验证码、Token、API Key、Cookie、节点 `server` / `password` / `uuid` / `pbk` 或订阅链接写入文档、日志或 Git 仓库。
2. **文件权限最小化**：真实节点配置 `tier1.yaml` 与 `mihomo_multiport.yaml` 必须保持 `chmod 600`，工作目录保持 `chmod 700`。
3. **仅回环监听 + Fail-Closed**：`allow-lan: false`，所有 listener 强制 `listen: 127.0.0.1`，兜底规则默认 `MATCH,REJECT`。
4. **出口 IP 脱敏**：`make_import.py` 默认隐藏出口 IP（`<hidden>`）；切勿将带 `--show-exit-ip` 的排查报告外传或提交。
5. **不碰会话与未授权 API**：不删除或外传 `~/.config/adspower_global` 下的会话数据；不绕过 Local API 的 `401 Unauthorized`。
6. **不点 Reset 修复内核**：遇到 `lost or damaged` 一律使用 `scripts/repair_kernel.sh` 无损修复。

## 10.2 `.gitignore` 防护范围

本仓库 `.gitignore` 默认拦截以下敏感文件与产物：
- 真实 YAML 配置：`*.yaml`、`*.yml`（仅放行 `templates/` 与 `.github/` 下的脱敏示例和 CI 工作流）；
- 节点与运行产物：`tier1.txt`、`adspower-import.txt`、`test-results.md`、`test_raw.tsv`、`port-map.tsv`、`*.pid`、`*.log`；
- 二进制与安装包：`*.zip`、`*.deb`、`*.crx`、`*.7z`、`mihomo`、`SunBrowser`；
- 密钥与环境变量：`*.pem`、`*.key`、`*recovery*`、`*.pdf`、`.env`、`.env.*`。

## 10.3 上线前 / 交付检查清单

### 环境与客户端
- [ ] AdsPower Global 已正确安装（`dpkg -l | grep adspower-global`）
- [ ] 已确认操作窗口为原生桌面 App（无浏览器地址栏）
- [ ] 原生 App 已登录并勾选 Remember password

### mihomo 本地多端口代理
- [ ] `tier1.yaml` 与 `mihomo_multiport.yaml` 权限均为 `600`
- [ ] `mihomo_multiport.yaml` 满足 `allow-lan: false`、所有 listener 均为 `127.0.0.1`、兜底规则为 `MATCH,REJECT`
- [ ] 仅运行一份 mihomo 实例（脚本方式或 `systemd --user` 二选一，无端口冲突）
- [ ] `ss -ltn` 实测所有 20001+ 端口全部仅绑定 `127.0.0.1`

### 测活与 AdsPower 配置
- [ ] 已执行 `scripts/test_ports.sh`（或一键流水线），失败端口已重试并自动剔除
- [ ] 已将 `adspower-import.txt` 批量导入 AdsPower，且 Check proxy 通过
- [ ] 目标 Profile 已绑定对应 `Socks5 127.0.0.1:PORT`，按 `REGION-PORT` 命名，且 WebRTC / 时区防泄露项已配置

### 内核与端到端验证
- [ ] `bash scripts/repair_kernel.sh --check` 返回正常（`SunBrowser` 可执行且标记文件完整）
- [ ] 每个 Profile 在原生 App 中均可顺利打开，且 `https://ipinfo.io/json` 实测国家码与绑定端口一致

### 开源提交与审计（修改仓库后必做）
- [ ] `python3 -m unittest discover -s tests -v` 全部通过
- [ ] `bash scripts/scan_secrets.sh` 输出 `SECRET_AUDIT=0`
