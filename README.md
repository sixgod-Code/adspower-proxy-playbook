# AdsPower 指纹浏览器 + mihomo 本地多端口代理保姆级实战手册 (`adspower-proxy-playbook`)

> **纯中文小白友好 · 从 0 部署 → 配置 → 上手使用 → 日常维护全流程指南**
> 适用环境：Linux x86-64（Debian 12/13、Ubuntu 22.04+ 桌面或远程桌面）+ AdsPower Global 8.12.17（内核标识 `2.9.2.0`）+ mihomo（Clash Meta）

---

## 一、这是做什么的？解决什么痛点？

如果你在 Linux 上使用 **AdsPower 指纹浏览器**，通常会被 4 个问题卡住：

1. **现代代理协议填不进去**：手里的干净家宽/ISP 节点多是 `SS`、`AnyTLS`、`VLESS`、`Hysteria2`、`Trojan` 协议，但 AdsPower 代理设置只认 `HTTP` / `HTTPS` / `SOCKS5`。
   - **本方案做法**：在本机运行轻量级 `mihomo`，把每个节点一对一映射成独立的 `127.0.0.1:20001`、`20002`、`20003`… 本地 `mixed`（HTTP + SOCKS5）端口，**每个浏览器 Profile 独占一个固定出口，绝不串 IP**。
2. **怕配置失误暴露真实 IP 或开放公网端口**：
   - **本方案做法**：强制 `allow-lan: false` + 仅监听 `127.0.0.1` + 兜底规则默认 **`MATCH,REJECT`（Fail-Closed 熔断）**——哪怕某条规则漏写也不会静默直连泄漏本机真实 IP。
3. **手动测节点、一条条填代理太痛苦**：
   - **本方案做法**：一键并发探测全部本地端口（失败自动重试 1 次），自动剔除挂掉的节点，直接生成 AdsPower 可整段粘贴的 `adspower-import.txt` 与脱敏中文测速报告 `test-results.md`。
4. **Linux 版 AdsPower 8.12.17 打开浏览器报错 `"The profile may be lost or damaged"`**：
   - **本方案做法**：官方 `.deb` 安装包内置的 `chrome.zip` 本身被截断 + 在线分片下载易缺片（**点弹窗里的 Reset 会陷入死循环**）；内置 `scripts/repair_kernel.sh` 可离线检测并一键无损下载、校验、安装官方完整 SunBrowser 内核。

### 工作原理一览

```mermaid
flowchart LR
  subgraph ADS["AdsPower 原生桌面 App (Linux)"]
    P1["Profile 1: HK-20001\nWebRTC 替换 · 时区自动"]
    P2["Profile 2: TW-20002\nWebRTC 替换 · 时区自动"]
    P3["Profile 3: JP-20003\nWebRTC 替换 · 时区自动"]
  end

  subgraph LOCAL["本地 mihomo (allow-lan: false · 仅监听 127.0.0.1)"]
    L1["127.0.0.1:20001 (mixed)"]
    L2["127.0.0.1:20002 (mixed)"]
    L3["127.0.0.1:20003 (mixed)"]
    FB["兜底规则: MATCH,REJECT\n未绑定流量直接阻断防漏流"]
  end

  subgraph UP["上游干净节点 (SS / AnyTLS / VLESS / Hy2)"]
    N1["HK 节点"]
    N2["TW 节点"]
    N3["JP 节点"]
  end

  P1 -->|"SOCKS5"| L1 --> N1
  P2 -->|"SOCKS5"| L2 --> N2
  P3 -->|"SOCKS5"| L3 --> N3
```

> **安全与零泄露声明**：本仓库不含任何账号密码、邮箱、Token、订阅链接、真实节点服务器地址、凭据或真实出口 IP。所有模板均采用 RFC 5737 / RFC 2606 占位符，并由 `scripts/scan_secrets.sh` 与 GitHub Actions CI 自动审计（`SECRET_AUDIT=0`）。

---

## 二、保姆级小白教程：从 0 部署 → 配置 → 上手使用

按下面 **9 个步骤** 从上往下逐条复制执行即可，无需任何进阶 Linux 经验。

### 部署前准备（3 样东西）

1. **一台带图形界面的 Linux x86-64 电脑/服务器**（Debian 12/13 或 Ubuntu 22.04+，本地桌面或 VNC/Xrdp 远程桌面均可）。
2. **一份 Clash / mihomo 格式的节点配置文件（`.yaml`）**：里边包含 `proxies:` 节点列表（可从 Clash Verge / OpenClash / 你的代理面板导出）。
3. **一个 AdsPower 账号**（Free 免费套餐即可，包含 2 个 Profile 额度）。

---

### 第一阶段：环境部署（Step 1 – Step 3）

#### Step 1：安装基础工具并下载本仓库

打开 Linux 终端，复制执行：

```bash
# 1. 安装基础依赖（Python3、PyYAML、curl、unzip、openssl、ss 等）
sudo apt update
sudo apt install -y git python3 python3-yaml curl unzip openssl iproute2 file gzip

# 2. 下载本仓库
git clone https://github.com/sixgod-Code/adspower-proxy-playbook.git
cd adspower-proxy-playbook
```

#### Step 2：安装 `mihomo` 代理核心（自动适配 x86-64 与 ARM64）

> 如果你电脑上已经装过 `mihomo`（运行 `which mihomo` 有输出），可以跳过本步。

```bash
mkdir -p ~/.local/bin

# 自动识别架构（x86-64 PC/服务器 -> amd64；树莓派/H618/ARM64 小主机 -> arm64）
case "$(uname -m)" in
  x86_64)  MIHOMO_ARCH="amd64" ;;
  aarch64) MIHOMO_ARCH="arm64" ;;
  *) echo "暂未自动匹配的架构：$(uname -m)，请手动前往 Releases 下载" >&2; exit 1 ;;
esac

# 从 MetaCubeX 官方 Release 自动下载最新版
MIHOMO_VER=$(curl -fsSL https://api.github.com/repos/MetaCubeX/mihomo/releases/latest | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])')
echo "即将安装 mihomo ${MIHOMO_VER} (${MIHOMO_ARCH})"

curl -fSL -o /tmp/mihomo.gz \
  "https://github.com/MetaCubeX/mihomo/releases/download/${MIHOMO_VER}/mihomo-linux-${MIHOMO_ARCH}-${MIHOMO_VER}.gz"
gunzip -c /tmp/mihomo.gz > ~/.local/bin/mihomo
chmod +x ~/.local/bin/mihomo
rm -f /tmp/mihomo.gz

# 验证安装成功（应输出 mihomo 版本号）
~/.local/bin/mihomo -v
```

> 提示：如果下载 GitHub 较慢，也可以手动去 [MetaCubeX/mihomo Releases](https://github.com/MetaCubeX/mihomo/releases) 下载对应架构的 `.gz` 包，解压后重命名为 `mihomo` 放到 `~/.local/bin/mihomo` 并执行 `chmod +x ~/.local/bin/mihomo`。

#### Step 3：安装并登录 AdsPower 原生桌面 App

1. 前往 AdsPower 官网下载 Linux x64 安装包（例如 `AdsPower-Global-8.12.17-x64.deb`）。
2. 在终端安装：
   ```bash
   sudo apt install -y ./AdsPower-Global-8.12.17-x64.deb
   # 确认已安装成功
   dpkg -l | grep -i adspower
   ```
3. 启动原生桌面 App（从桌面应用菜单点 **AdsPower Global**，或在终端执行）：
   ```bash
   DISPLAY="${DISPLAY:-:0}" nohup "/opt/AdsPower Global/adspower_global" > /tmp/adspower-launch.log 2>&1 &
   ```
4. **新手最容易踩的坑——确认你打开的是「原生桌面 App」而不是「浏览器网页版」**：
   - **原生桌面 App**：窗口顶部有 `File / Edit / Window / Help` 菜单，**没有网页地址栏**，标题显示 `AdsPower Browser | 8.12.17 | 2.9.2.0`。
   - **网页版（`app.adspower.com`）**：长得很像，但**不能启动浏览器窗口**，点 Open 会报错 `Open a browser function requires the use of software in AdsPower`。
5. 在原生 App 里输入账号密码登录，**务必勾选 `Remember password`**，方便下次直接打开免登录。

---

### 第二阶段：一键生成多端口代理并自动测活（Step 4 – Step 5）

#### Step 4：放入你的节点 YAML 文件

把你准备好的 Clash/mihomo 节点文件复制到 `~/adspower-proxies/tier1.yaml`，并把权限收紧为仅当前用户可读：

```bash
mkdir -p ~/adspower-proxies
chmod 700 ~/adspower-proxies

# 将 /path/to/your-nodes.yaml 替换成你自己的节点文件路径
cp /path/to/your-nodes.yaml ~/adspower-proxies/tier1.yaml
chmod 600 ~/adspower-proxies/tier1.yaml
```

检查一下节点有没有正确识别（安全查看，不会打印密码和服务器地址）：

```bash
python3 - <<'PY'
import os, yaml
d = yaml.safe_load(open(os.path.expanduser("~/adspower-proxies/tier1.yaml"), encoding="utf-8")) or {}
proxies = d.get("proxies") or []
print(f"共检测到 {len(proxies)} 个节点：")
for p in proxies[:20]:
    print(f"  [{p.get('type', '?')}] {p.get('name', '?')}")
PY
```

> 可选进阶：如果你有一份提前整理好的固定端口清单（`tier1.txt`，格式见 [templates/tier1.example.txt](templates/tier1.example.txt)），一起放进 `~/adspower-proxies/tier1.txt` 即可，脚本会自动按清单分配固定端口；**没有 `tier1.txt` 完全不影响**，脚本会自动从 `20001` 端口开始分配。

#### Step 5：一键跑通流水线（生成配置 → 安全启动 → 并发测活 → 输出导入文件）

在仓库目录 `adspower-proxy-playbook` 中执行：

```bash
# 推荐小白直接跑这一行：自动过滤订阅里的“剩余流量/到期时间”伪节点 + 同服务器去重
PROXY_DIR=~/adspower-proxies \
DEDUP_SERVER=1 \
EXCLUDE_REGEX='剩余流量|套餐到期|过期时间|官网|重置' \
bash scripts/run_proxy_pipeline.sh
```

> 如果你放了 `tier1.txt`（固定端口表），直接运行更简单：
> ```bash
> PROXY_DIR=~/adspower-proxies bash scripts/run_proxy_pipeline.sh
> ```

这一条命令会自动帮你做完 4 件事：
1. 生成防暴露、Fail-Closed（`MATCH,REJECT`）的 `~/adspower-proxies/mihomo_multiport.yaml`（权限 `600`）；
2. 启动本地 `mihomo`，并强制确认全部端口只绑定 `127.0.0.1`；
3. 并发通过 SOCKS5 测试每个端口真实出口（失败自动重试 1 次），剔除连不上的节点；
4. 生成两份结果文件，立即查看：
   ```bash
   # 查看中文测速报告（默认隐藏真实出口 IP，可安全截图留档）
   cat ~/adspower-proxies/test-results.md

   # 查看 AdsPower 批量导入清单（只保留可用端口）
   cat ~/adspower-proxies/adspower-import.txt
   ```

`adspower-import.txt` 的内容长这样（每行一个可用本地代理）：

```text
socks5://127.0.0.1:20001{HK-HOME-01}
socks5://127.0.0.1:20002{TW-ISP-01}
socks5://127.0.0.1:20003{JP-ISP-01}
```

---

### 第三阶段：在 AdsPower 客户端导入代理并配置 Profile（Step 6 – Step 7）

#### Step 6：一键批量导入代理

1. 回到 **AdsPower 原生桌面 App**，点击左侧菜单 **Proxies（代理管理）**。
2. 点击右上角 **Add proxy（添加代理）**，切换到 **批量添加（多行粘贴）** 模式。
3. 把上一步 `cat ~/adspower-proxies/adspower-import.txt` 输出的全部内容直接复制粘贴进去。
4. 确认界面自动识别出：代理类型 **`Socks5`**、主机 **`127.0.0.1`**、端口 **`20001+`**、备注 **`HK-HOME-01`**（用户名和密码留空）。
5. 点击 **Check proxy（检查代理）**，看到绿色连通并显示对应国家/地区后，点击保存。

#### Step 7：创建/编辑 Profile 并做好防泄露设置

1. 点击左侧菜单 **Profiles（环境管理）**，新建或编辑一个环境（Free 套餐一般有 2 个免费环境）。
2. **命名建议**：按 `地区-端口` 命名（例如 `HK-20001`、`TW-20002`），以后一眼就知道这个浏览器走的哪条线路。
3. **选择代理**：在 Proxy 栏选择 **Saved proxies（已保存的代理）**，选中对应的 `127.0.0.1:20001`。
4. **必改的 4 项防泄露指纹设置**（避免 IP 在香港、浏览器却暴露真实时区或宿主机 IP）：
   - **WebRTC**：优先选 **替换（Replace，基于代理 IP）** 或 **禁用**（比 `Proxy UDP` 更不受上游 UDP 丢包影响）；
   - **时区（Timezone）**：选 **基于 IP 自动匹配**；
   - **地理位置（Geolocation）**：选 **基于 IP 自动匹配** 或 **询问/禁用**；
   - **语言（Language）**：选 **基于 IP 自动匹配** 或与目标地区一致；
   - **指纹一致性**：关闭「每次启动随机指纹」，保持同一 Profile 长期固定；硬件核数（如 `4/8/12/16`）、显卡型号与系统类型保持协调（详见 [docs/11-ip-and-fingerprint-audit.md](docs/11-ip-and-fingerprint-audit.md)）。
5. 点击保存。

---

### 第四阶段：启动浏览器、内核一键修复与防泄露验真（Step 8 – Step 9）

#### Step 8：打开 Profile（遇到 `lost or damaged` 一键修复）

在 **Profiles** 列表中点击目标环境右侧的 **Open（打开）**。

- **情况 A（正常弹出浏览器窗口）**：直接进入 Step 9 验真。
- **情况 B（弹窗报错 `The profile may be lost or damaged, please try to reset and reopen it`）**：
  > **高危警告：千万不要点击弹窗里的 Reset！** 点 Reset 会删掉内核目录并再次解压安装包里损坏的 `chrome.zip`，越点越坏！

  直接回到终端运行一键无损修复脚本：
  ```bash
  # 先检查状态（会自动离线确认内置 chrome.zip 是否截断）
  bash scripts/repair_kernel.sh --check

  # 一键从官方源下载完整 SunBrowser 内核，校验大小/MD5/zip 后无损安装
  bash scripts/repair_kernel.sh
  ```
  看到 `[repair_kernel] 修复完成` 后，**不需要重启 AdsPower**，直接回原生 App 再点一次 **Open** 即可秒开！

#### Step 9：30 秒端到端防泄露验真

在刚打开的指纹浏览器地址栏依次核对：

1. 打开 `https://ipinfo.io/json`：
   - 核对 `country`、`city`、`org` 与该 Profile 绑定端口的地区一致（**绝不能是本机直连所在地区**）；
   - 核对 `timezone` 是否与目标地区一致（可在浏览器按 `F12` → Console 输入 `Intl.DateTimeFormat().resolvedOptions().timeZone` 对比）。
2. （可选深度体检）打开 `https://browserleaks.com/webrtc`、`https://browserleaks.com/dns` 或 Net.Coffee 等综合检测页，核对：
   - 未泄露宿主机真实 IP 与本地 DNS；
   - 访问双栈站点时出口未从住宅 IPv4 漂移为异地机房 IPv6（若遇到漂移，可加 `FORCE_IPV4=1` 重试或更换纯 IPv4 住宅节点，详见 [docs/11-ip-and-fingerprint-audit.md](docs/11-ip-and-fingerprint-audit.md)）；
   - `WebGL` 正常渲染（如在无 GPU Linux 容器中显示「不支持」，请按 [docs/11-ip-and-fingerprint-audit.md](docs/11-ip-and-fingerprint-audit.md) 排查软渲染，或改在真实 Windows 桌面机运行 AdsPower）。
3. 验证无误后，就可以放心投入日常使用！

---

## 三、日常使用与长期维护速查卡

### 1. 让 mihomo 开机自启、崩溃自动拉起（强烈推荐）

如果每次开机或重启电脑都手动运行 `start.sh` 太麻烦，可以用 `systemd --user` 托管（只需配置一次，以后永久后台常驻）：

```bash
# 先停掉前面脚本启动的临时进程，避免端口冲突
PROXY_DIR=~/adspower-proxies bash scripts/stop.sh

# 安装用户级 systemd 服务
mkdir -p ~/.config/systemd/user
cp templates/mihomo-adspower.service.example ~/.config/systemd/user/mihomo-adspower.service

# 生效并立即启动
systemctl --user daemon-reload
systemctl --user enable --now mihomo-adspower.service
systemctl --user status mihomo-adspower.service

# 可选：即使退出桌面/断开 SSH 也保持代理在后台运行
loginctl enable-linger "$USER"
```

> 注意：`scripts/start.sh` 和 `systemd --user` **二选一**即可，不要同时开两份。

### 2. 日常高频运维命令

| 你想做什么 | 直接复制执行 |
|---|---|
| **查看 mihomo 是否活着 & 监听了哪些端口** | `pgrep -af mihomo && ss -ltn \| grep '127\.0\.0\.1:20'` |
| **单独复测某个端口（比如 `20001`）通不通** | `curl -sS --socks5-hostname 127.0.0.1:20001 --max-time 15 https://ipinfo.io/json` |
| **重新测一遍全部端口，刷新导入文件** | `PROXY_DIR=~/adspower-proxies bash scripts/run_proxy_pipeline.sh` |
| **更新了 `tier1.yaml` 节点，强制重建配置并重载** | `PROXY_DIR=~/adspower-proxies REGENERATE=1 DEDUP_SERVER=1 bash scripts/run_proxy_pipeline.sh`（若用 systemd 则改为 `make_multiport.py` 后执行 `systemctl --user restart mihomo-adspower.service`） |
| **手动停止脚本启动的 mihomo** | `PROXY_DIR=~/adspower-proxies bash scripts/stop.sh` |
| **检查内核健康状态** | `bash scripts/repair_kernel.sh --check` |
| **查看代理日志排查报错** | `tail -n 40 ~/adspower-proxies/mihomo.log` |

### 3. 小白高频问题 30 秒排障

- **问题 1：浏览器突然全部打不开网页了？**
  - 多半是电脑重启后 `mihomo` 没起来。运行 `PROXY_DIR=~/adspower-proxies bash scripts/start.sh`（或按上文配置 `systemd --user` 一劳永逸）。
- **问题 2：别的 Profile 能上网，唯独某一个 Profile 断网了？**
  - 先在终端测它的端口：`curl -sS --socks5-hostname 127.0.0.1:20003 --max-time 15 https://ipinfo.io/json`。如果报 `rc=52` / `rc=35`，说明上游这条节点临时挂了，在 AdsPower 里给该 Profile 切换另一个同地区可用端口即可。
- **问题 3：点击 Open 没反应或提示 `requires the use of software in AdsPower`？**
  - 你打开的是网页版 `app.adspower.com`，请切换回 Linux 原生桌面 App。
- **问题 4：打开 Profile 报错 `The profile may be lost or damaged`？**
  - **绝不点 Reset**，直接执行 `bash scripts/repair_kernel.sh`。

更多 14 类完整故障排查见 [docs/09-troubleshooting.md](docs/09-troubleshooting.md)。

---

## 四、进阶玩法：Windows 真机 + 独立局域网代理盒（ARM64/LXC）与浏览器选型

如果你希望彻底解决无头 Linux 的 `WebGL = 不支持` 痛点、同时不干扰主力机日常梯子或家里主旁路由，推荐采用 **「Windows 真机跑指纹浏览器 + 闲置 ARM64 小主机 / 轻量 LXC 做 7×24 多端口代理盒」** 架构：

- 代理盒运行本仓库同一套脚本，只需指定 `LISTEN_HOST=<内网IP>` 与 `PROXY_AUTH='user:pass'`（脚本强制鉴权、严禁 `0.0.0.0`），并设 `LOG_LEVEL=warning` 保护 eMMC/TF 卡；
- 本方案不仅适用于 AdsPower，对 **`Camoufox`（开源无限窗口 Firefox）**、**`BitBrowser`（10 免费）**、**`Dolphin Anty`（5 免费）**、**`MoreLogin`**、**`ixBrowser`** 等所有主流指纹浏览器 100% 通用。
- 完整架构图、防套娃铁律与 2026 主流指纹浏览器选型对比见 **[docs/12-windows-and-lan-proxy-box.md](docs/12-windows-and-lan-proxy-box.md)**。

---

## 五、仓库目录与进阶文档导航

```text
adspower-proxy-playbook/
├── README.md                                  本文件：小白保姆级从 0 部署到使用完整教程
├── AGENTS.md                                  面向贡献者与 AI 助手的安全协作规范
├── LICENSE                                    MIT 开源协议
├── .gitignore                                 拦截真实 YAML、密钥、二进制与运行产物
├── .gitattributes                             强制 LF 换行符，避免跨平台 bash CRLF 报错
├── docs/
│   ├── 01-environment.md                      Linux 环境、mihomo 与 AdsPower 安装及原生窗口识别
│   ├── 02-accounts-login.md                   账号登录、Web 版与原生 App 差异及会话保护
│   ├── 03-prepare-nodes.md                    节点文件准备（tier1.yaml / tier1.txt 格式规范）
│   ├── 04-mihomo-multiport.md                 mihomo 多端口生成、安全启动与 systemd 持久化
│   ├── 05-testing-and-import-file.md          并发测活与 AdsPower 批量导入文件生成
│   ├── 06-configure-adspower.md               AdsPower 批量导入代理、Profile 分配与防泄露设置
│   ├── 07-kernel-repair.md                    Linux 8.12.17 内核损坏深度根因分析与无损修复
│   ├── 08-e2e-verification.md                 端到端出口、WebRTC 与时区一致性验证
│   ├── 09-troubleshooting.md                  14 类高频故障排查速查表
│   ├── 10-security-and-checklist.md           安全红线与交付检查清单
│   ├── 11-ip-and-fingerprint-audit.md         代理纯净度、双栈 IPv6 漂移与指纹防穿帮深度指南
│   └── 12-windows-and-lan-proxy-box.md        Windows 真机 + 独立局域网代理盒与主流指纹浏览器选型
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
│   ├── camoufox_launch.example.py             Camoufox 持久化启动模板（固定 locale 避开 geoip 方言坑）
│   ├── tier1.example.txt                      脱敏节点清单格式示例
│   ├── adspower-import.example.txt            AdsPower 批量导入格式示例
│   └── test-results.example.md                中文测速报告示例
└── tests/
    └── test_scripts.py                        核心脚本单元测试（覆盖配置生成、导入清洗与安全扫描）
```

## 六、开发测试与安全审计

提交修改前请本地验证单元测试与零泄露审计：

```bash
python3 -m unittest discover -s tests -v
bash scripts/scan_secrets.sh
```

## License

[MIT](LICENSE)
