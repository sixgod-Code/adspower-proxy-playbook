# AdsPower 指纹浏览器 + mihomo 本地多端口代理实战手册（Playbook）

> **纯中文保姆级开源实战指南** · 适用环境：Linux（Debian / Ubuntu x86-64）+ AdsPower Global 8.12.17（内核标识 `2.9.2.0`）+ mihomo（Clash Meta）

一套可直接复现的 **AdsPower Linux 版 + 本地 mihomo 多端口 SOCKS5 代理 + SunBrowser 内核损坏无损修复** 完整运维手册与自动化脚本套件。

## 解决什么痛点？

1. **协议不兼容**：主流干净 ISP/家宽节点多为 `SS` / `AnyTLS` / `VLESS` 协议，AdsPower 无法直接填写；通过本地 `mihomo` 一键将每个节点映射为独立 `127.0.0.1:20001+` `mixed`（HTTP + SOCKS5）端口，互不串流。
2. **防暴露与防漏流（Fail-Closed）**：强制 `allow-lan: false` + 仅监听 `127.0.0.1` + 兜底规则 `MATCH,REJECT`（即便某个 listener 误配也不会静默直连泄漏本机真实 IP）。
3. **自动测活与批量导入**：并发探测所有本地端口（含限流控制与失败自动重试），自动剔除失活节点，一键生成 AdsPower 批量导入文件 `adspower-import.txt` 与脱敏中文测速报告 `test-results.md`。
4. **根治 Linux 版 AdsPower 8.12.17 内核损坏**：深度拆解并自动化修复打开 Profile 报错 `"The profile may be lost or damaged, please try to reset and reopen it"`（根因：官方安装包内置 `app.asar` 中的 `chrome.zip` 被截断 + 分片下载缺片，且点击 Reset 会反复触发死循环）。

> **安全与零泄露声明**：本仓库不包含任何账号密码、邮箱、恢复短语、Token、API Key、订阅链接、真实节点服务器地址、凭据或真实出口 IP。所有配置与表格示例均采用 RFC 5737 / RFC 2606 占位符，并内置 `scripts/scan_secrets.sh` 与 GitHub Actions CI 自动审计（`SECRET_AUDIT=0`）。

---

## 目录结构

```text
adspower-proxy-playbook/
├── README.md                                  项目总览与快速开始
├── AGENTS.md                                  面向贡献者与 AI 助手的协作安全规范
├── LICENSE                                    MIT 开源协议
├── .gitignore                                 拦截真实 YAML、密钥、二进制与运行产物
├── .gitattributes                             强制 LF 换行符，避免跨平台 bash CRLF 报错
├── docs/
│   ├── 01-environment.md                      Linux 环境安装、目录结构与原生窗口识别
│   ├── 02-accounts-login.md                   账号登录、Web 版与原生 App 差异及会话保护
│   ├── 03-prepare-nodes.md                    节点文件准备（tier1.yaml / tier1.txt 格式规范）
│   ├── 04-mihomo-multiport.md                 mihomo 多端口生成、安全启动与 systemd 持久化
│   ├── 05-testing-and-import-file.md          并发测活与 AdsPower 批量导入文件生成
│   ├── 06-configure-adspower.md               AdsPower 批量导入代理、Profile 分配与防泄露设置
│   ├── 07-kernel-repair.md                    Linux 内核损坏深度根因分析与无损修复指南
│   ├── 08-e2e-verification.md                 端到端出口、WebRTC 与时区一致性验证
│   ├── 09-troubleshooting.md                  高频故障排查速查表
│   └── 10-security-and-checklist.md           安全红线与交付检查清单
├── scripts/
│   ├── make_multiport.py                      由 YAML（可选 tier1.txt）生成 Fail-Closed 多端口配置
│   ├── start.sh                               安全启动 mihomo（强校验 127.0.0.1 绑定与端口冲突）
│   ├── stop.sh                                精准停止当前配置目录对应的 mihomo 实例
│   ├── test_ports.sh                          无竞态并发 SOCKS5 探测（自动读取配置端口，失败重试 1 次）
│   ├── make_import.py                         生成 adspower-import.txt 与脱敏中文报告 test-results.md
│   ├── run_proxy_pipeline.sh                  一键流水线：生成配置 → 启动/重载 → 测活 → 生成导入文件
│   ├── repair_kernel.sh                       离线检查 app.asar 并自动下载/校验/无损安装 SunBrowser 内核
│   └── scan_secrets.sh                        零泄露安全扫描脚本（输出 SECRET_AUDIT=0）
├── templates/
│   ├── mihomo_multiport.example.yaml          脱敏多端口配置示例（含 MATCH,REJECT 熔断）
│   ├── mihomo-adspower.service.example        systemd 用户级持久化托管单元示例
│   ├── tier1.example.txt                      脱敏节点清单格式示例
│   ├── adspower-import.example.txt            AdsPower 批量导入格式示例
│   └── test-results.example.md                中文测速报告示例
└── tests/
    └── test_scripts.py                        核心脚本单元测试（覆盖配置生成、导入清洗与安全扫描）
```

---

## 快速开始（5 分钟跑通）

### 前置依赖

- Linux x86-64（推荐 Debian 12+ / Ubuntu 22.04+），已安装 `python3`（3.10+）、`python3-yaml`（或 `pip install pyyaml`）、`curl`、`unzip`、`openssl`、`iproute2`（`ss`）。
- 已下载 `mihomo` 二进制并放入 `PATH`（或通过 `MIHOMO_BIN` 指定路径）。
- 已准备 Clash/mihomo 格式节点文件 `~/adspower-proxies/tier1.yaml`（可选配 `tier1.txt` 指定固定端口映射）。

### 一键执行

```bash
# 1. 克隆仓库
git clone https://github.com/sixgod-Code/adspower-proxy-playbook.git
cd adspower-proxy-playbook

# 2. 放入你自己的节点配置（确保权限 600，绝不提交到 git）
mkdir -p ~/adspower-proxies
cp /path/to/your-nodes.yaml ~/adspower-proxies/tier1.yaml
chmod 600 ~/adspower-proxies/tier1.yaml

# 3. 一键生成多端口配置、安全启动 mihomo、并发测活并生成 AdsPower 导入文件
#    如 mihomo 不在 PATH 中，可加 MIHOMO_BIN=/path/to/mihomo
#    如未提供 tier1.txt 且想按 server:port 去重，可加 DEDUP_SERVER=1
PROXY_DIR=~/adspower-proxies bash scripts/run_proxy_pipeline.sh

# 4. 查看脱敏测试报告与 AdsPower 批量导入清单
cat ~/adspower-proxies/test-results.md
cat ~/adspower-proxies/adspower-import.txt

# 5. 若 AdsPower 打开 Profile 报错 "lost or damaged"，先检查再无损修复内核（切勿点 Reset！）
bash scripts/repair_kernel.sh --check
bash scripts/repair_kernel.sh
```

> GUI 操作步骤（登录原生客户端、批量粘贴导入代理、绑定 Profile、防泄露核验）请按 `docs/02` → `docs/06` → `docs/08` 顺序操作。

---

## 推荐阅读与排障顺序

1. **首次部署**：`docs/01` → `docs/02` → `docs/03` → `docs/04` → `docs/05` → `docs/06` → `docs/08`。
2. **遇到 Profile 打不开 / Kernel 报错**：直接看 `docs/07-kernel-repair.md`，运行 `scripts/repair_kernel.sh`。
3. **日常排障**：查 `docs/09-troubleshooting.md`。
4. **长期挂机运行**：参考 `docs/04-mihomo-multiport.md` 配置 `systemd --user` 服务持久化，避免终端断开或机器重启后代理离线。
5. **贡献代码或归档前**：运行单元测试与零泄露审计：
   ```bash
   python3 -m unittest discover -s tests -v
   bash scripts/scan_secrets.sh
   ```

## License

[MIT](LICENSE)
