# AGENTS.md — 贡献者与 AI 助手操作规范

本文件定义了修改、维护或执行本仓库 Playbook 时的强制安全红线与工程规范。

## 1. 安全与零泄露红线

1. **严禁写入或提交任何敏感信息**：账号密码、邮箱、恢复短语、验证码、Token、API Key、Cookie、代理节点的 `server` / `password` / `uuid` / `pbk` / 订阅链接、以及真实公网出口 IP。
2. **查看真实配置时只检视结构字段**，禁止在终端日志或对话中直接 `cat` 真实 `tier1.yaml` / `mihomo_multiport.yaml`：
   ```bash
   grep -nE '^(allow-lan|mode|ipv6|listeners)' "$CONFIG"
   grep -nE '^[[:space:]]+(listen|port|type|proxy):' "$CONFIG"
   ```
3. **文档与模板一律使用占位符**：邮箱用 `<account-email>` 或 RFC 2606（`@example.invalid`），IP 用 RFC 5737（`192.0.2.x` / `198.51.100.x` / `203.0.113.x`），凭据用 `*_PLACEHOLDER`。
4. **提交前必须通过秘密扫描**：执行 `bash scripts/scan_secrets.sh` 且确认输出 `SECRET_AUDIT=0`。

## 2. mihomo 安全边界

- 所有本地端口必须严格绑定 `127.0.0.1`，且 `allow-lan: false`，防止代理端口暴露到局域网或公网。
- 默认兜底规则保持 `MATCH,REJECT`（Fail-Closed），避免 listener 配置遗漏时流量静默直连暴露本机 IP。
- 使用 `scripts/start.sh` / `scripts/stop.sh`（或 systemd user service）管理指定 `$PROXY_DIR` 实例，避免与其他代理进程端口冲突或误杀无关进程。

## 3. AdsPower 操作边界

- **Web 版与原生 App 区分**：Web 版（`https://app.adspower.com`）无法直接启动本地浏览器内核；打开 Profile 与端到端出口验证必须在原生桌面 App 中进行。
- **严禁点击 Reset 修复内核**：若遇到 `The profile may be lost or damaged`，禁止使用界面上的 Reset（它会删掉 `chrome_<ver>` 并重新解压损坏的内置 `chrome.zip`），必须按 `docs/07-kernel-repair.md` 使用 `scripts/repair_kernel.sh` 无损安装官方完整包。
- **严禁绕过 Local API 401**：不得从 `~/.config/adspower_global` 的本地存储、Cookie 或二进制中提取凭证来绕过未授权 API；不得擅自删除 `~/.config/adspower_global` 会话目录。

## 4. 工程质量与验证标准

任何脚本改动提交前，需满足：
1. 所有 `.sh` 脚本通过 `bash -n` 语法检查，并保持 Unix `LF` 换行符与 `0755` 可执行权限；
2. 所有 `.py` 脚本通过 `python3 -m py_compile` 语法检查；
3. 单元测试全部通过：`python3 -m unittest discover -s tests -v`；
4. 零泄露审计通过：`bash scripts/scan_secrets.sh` 输出 `SECRET_AUDIT=0`。
