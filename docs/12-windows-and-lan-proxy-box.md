# 12 — 进阶架构：Windows 真机 + 独立局域网代理盒（ARM64 / LXC）与主流指纹浏览器选型

> 如果你已经在 Linux 跑通了本地多端口代理，但遇到了「无头容器 WebGL 不支持」「不想和主力机日常代理软件/家里主旁路由冲突」「想用免费无限窗口浏览器」等进阶需求，本篇提供经过实测验证的最优架构方案。

---

## 12.1 为什么推荐「Windows 真机跑浏览器 + 独立轻量 Linux 代理盒」？

相比把 AdsPower 和代理塞在同一台无头 Linux 机器里，将**指纹浏览器**与**多端口代理池**物理解耦有 4 大不可替代的优势：

```mermaid
flowchart LR
  subgraph WIN["Windows 主力桌面机（真物理显卡 · 真 WebGL · 真字体）"]
    B1["指纹浏览器窗口 1\n(AdsPower / Camoufox / BitBrowser)"]
    B2["指纹浏览器窗口 2"]
  end

  subgraph BOX["独立轻量 Linux / ARM64 代理盒（2-4W 7×24 常驻 · 网关直指主路由）"]
    M1["<LAN_IP>:20002 (带账密鉴权)\n强制走节点 A · 不走分流"]
    M2["<LAN_IP>:20003 (带账密鉴权)\n强制走节点 B · 不走分流"]
    FB["兜底规则: MATCH,REJECT"]
  end

  subgraph ROUTER["主路由（直连外网，不经过家里旁路由防套娃）"]
    UP["上游干净家宽节点\n(SS / AnyTLS / VLESS / Hy2)"]
  end

  B1 -->|"SOCKS5 + 鉴权"| M1 --> UP
  B2 -->|"SOCKS5 + 鉴权"| M2 --> UP
```

1. **彻底消灭指纹硬件破绽**：Windows 真机原生拥有物理 GPU（Direct3D11 WebGL）和真实 Windows 字体库，彻底避免 Linux 无头容器 `WebGL = 不支持` 的风控硬伤；也无需折腾 Linux 版 AdsPower 的内核截断 Bug。
2. **本机零代理冲突**：Windows 本机不需要额外装或改代理客户端，也不怕日常上网开关全局 TUN 模式误伤正在跑的指纹浏览器。
3. **绝不干扰家里主力旁路由**：
   - 如果直接让指纹浏览器蹭家里主力旁路由（如 OpenClash / HomeProxy）的默认透明代理或单一端口，会有 3 个问题：① 切节点会影响全家人上网；② 会经过「国内外分流规则」导致部分请求直连暴露本机宽带 IP；③ 无法多窗口并发走不同国家。
   - 用独立代理盒则 **100% 强制全局走指定节点、与全家网络完全隔离**。
4. **2–4W 超低功耗 7×24 常驻**：随便一台闲置的 **ARM64 开发板/电视盒**（如 Armbian Debian 13 小主机，2–4W 静音）或虚拟化轻量 LXC（256 MB 内存即可），就能 7×24 稳定承载整个局域网（Windows、Mac、手机）的干净多端口池；哪怕高功耗主力 PC / AI 算力机平时关机也完全不受影响。

---

## 12.2 独立局域网代理盒部署指南（3 条铁律 + 一行命令）

### 部署前必守的 3 条铁律

1. **代理盒网关必须直指主路由（绝不能指向家里旁路由）**：否则代理盒连接上游节点时会钻进旁路由，形成**双层代理套娃**，延迟翻倍且极易断流。
2. **监听内网 IP 必须强制启用鉴权（严禁裸奔或监听 `0.0.0.0`）**：本仓库脚本已内置硬拦截——当 `--listen` 非 `127.0.0.1` 时，必须提供 `--auth 用户名:密码`，且永久拒绝 `0.0.0.0`。
3. **eMMC / TF 卡小主机护盘**：设置 `LOG_LEVEL=warning`，并将日志重定向到内存盘 `/tmp/mihomo.log`，避免高频写日志损耗闪存寿命。

### 一键部署（自动兼容 x86-64 与 ARM64）

```bash
# 1. 自动识别 CPU 架构（amd64 / arm64）安装 mihomo
mkdir -p ~/.local/bin
ARCH=$(uname -m)
case "$ARCH" in
  x86_64)  MIHOMO_ARCH="amd64" ;;
  aarch64) MIHOMO_ARCH="arm64" ;;
  *) echo "不支持的架构：$ARCH" >&2; exit 1 ;;
esac
MIHOMO_VER=$(curl -fsSL https://api.github.com/repos/MetaCubeX/mihomo/releases/latest | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])')
curl -fSL -o /tmp/mihomo.gz "https://github.com/MetaCubeX/mihomo/releases/download/${MIHOMO_VER}/mihomo-linux-${MIHOMO_ARCH}-${MIHOMO_VER}.gz"
gunzip -c /tmp/mihomo.gz > ~/.local/bin/mihomo && chmod +x ~/.local/bin/mihomo && rm -f /tmp/mihomo.gz

# 2. 放入节点文件并收紧权限
mkdir -p ~/adspower-proxies && chmod 700 ~/adspower-proxies
cp /path/to/your-nodes.yaml ~/adspower-proxies/tier1.yaml
chmod 600 ~/adspower-proxies/tier1.yaml

# 3. 一键生成带鉴权的多端口配置、启动、测活并生成 Windows 可直接导入的文件
#    将 192.0.2.50 替换为你代理盒的实际局域网 IP，将 demo:REPLACE_WITH_STRONG_PASS 替换为强密码
PROXY_DIR=~/adspower-proxies \
LISTEN_HOST=192.0.2.50 \
PROXY_AUTH='demo:REPLACE_WITH_STRONG_PASS' \
LOG=/tmp/mihomo.log \
LOG_LEVEL=warning \
DEDUP_SERVER=1 \
EXCLUDE_REGEX='剩余流量|套餐到期|过期时间|官网' \
REGENERATE=1 \
bash scripts/run_proxy_pipeline.sh
```

生成的 `~/adspower-proxies/adspower-import.txt` 权限自动设为 `600`，内容格式如下（密码中的特殊字符会自动 URL 编码）：

```text
socks5://demo:REPLACE_WITH_STRONG_PASS@192.0.2.50:20001{HK-HOME-01}
socks5://demo:REPLACE_WITH_STRONG_PASS@192.0.2.50:20002{TW-ISP-01}
```

直接复制粘贴到 Windows 本机的指纹浏览器即可使用！长期挂机请按 `docs/04-mihomo-multiport.md` 配置 `systemd --user` 开机自启。

---

## 12.3 如果没有额外小主机：Windows 单机怎么玩？

在 Windows 本机上同样可以跑通，有 2 种轻量方案：

1. **Clash Verge Rev 内置 `listeners`（最省心）**：
   - Clash Verge Rev 底层就是 `mihomo`。在它的「订阅配置 → 扩展配置（Merge）」中直接注入 `listeners:`（`20001+` 仅监听 `127.0.0.1`），即可在保留图形界面的同时把不同节点映射到不同本地端口。
   - **注意**：务必关闭全局 **TUN 模式**（或做好回环排除），避免和指纹浏览器端口互相干扰。
2. **独享静态住宅 SOCKS5（最省事、防连坐）**：
   - 如果需要保护封不起的高价值核心账号，直接选用正规服务商的**独享静态住宅 ISP 代理**（原生即为 `socks5://host:port:user:pass`），可直接填入任何指纹浏览器，**无需本地代理软件做协议转换**，且不会被共享机场同车人连坐。

---

## 12.4 为什么所有主流指纹浏览器都需要这套转换？+ 2026 主流选型对比

### 协议共性

主流商业指纹浏览器面向跨境电商合规运营，均**不内置** Xray / sing-box / mihomo 翻墙内核，原生**只支持 `HTTP` / `HTTPS` / `SOCKS5`**（个别支持 `SSH`），均无法直接填入 `SS` / `AnyTLS` / `VLESS` / `Trojan` / `Hysteria2`。因此，只要使用机场或自建现代协议节点，**本仓库的 mihomo 多端口转换方案对以下全部浏览器 100% 通用**。

### 主流指纹浏览器横向对比

| 浏览器 | 支持代理协议 | 免费额度 | 核心优势 | 局限性 | 典型适用场景 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`Camoufox`**<br>*(开源)* | HTTP / SOCKS5 | **永久免费、无限窗口** | **100% 开源本地运行、零商业云端上传**；基于 C++ 级魔改 Firefox，天然避开 Chromium 高压风控靶心，支持 Playwright 自动化 | 无商业图形化团队面板，需通过脚本/封装启动器管理环境 | 追求极致隐私零上传、需要无限窗口、会用脚本或搭配 AI 助手管理的用户 |
| **`AdsPower`** | HTTP / HTTPS / SOCKS5 / SSH | **2 个环境** | 商业 Chromium 指纹自洽度头部水准，通过 SOC 2 安全认证，RPA / 同步器 / Local API 生态最成熟 | 免费额度少（仅 2 个），扩容需按月付费 | 1–2 个高价值核心账号（强依赖 Chrome 插件与成熟界面） |
| **`BitBrowser`**<br>*(比特浏览器)* | HTTP / HTTPS / SOCKS5 | **10 个环境** | 免费档直接给 10 窗口且不阉割窗口同步器、RPA、Local API，可视化多开性价比最高 | 闭源商业客户端，高敏账号建议关闭云同步 | 需要 3–10 个可视化 Chrome 窗口的个人用户 |
| **`Dolphin Anty`** | HTTP / HTTPS / SOCKS5 / SSH | **5 个环境** | 海外团队出品，界面清爽，海外广告投放与社媒矩阵口碑好 | 超 5 窗口付费门槛偏高 | 3–5 个窗口的海外社媒/广告投放 |
| **`MoreLogin`** | HTTP / HTTPS / SOCKS5 | **2 个环境** | Chrome / Firefox 双核 + 云手机协同，移动端模拟能力突出 | 免费额度少，云手机需付费 | TikTok 等移动端 App 矩阵 |
| **`ixBrowser`** | HTTP / HTTPS / SOCKS5 | 环境数不限 *(限日打开次数)* | 创建基础环境宽松，轻量隔离 Cookie 够用 | 强风控站的深度硬件指纹对抗弱于头部产品 | 大量低敏感度测试小号 |
| **`Hubstudio`** | HTTP / HTTPS / SOCKS5 / SSH | 免费档受限 | 老牌跨境工具，原生对接商业住宅代理商方便 | 同样不支持现代加密协议，免费档限制较多 | 习惯一站式直购内置住宅 IP 的卖家 |

### 推荐的零成本双核组合

- **日常主力无限多开 + 极致隐私**：**`Camoufox`**（本地持久化 `user_data_dir` + 显式固定标准 `locale` + 直连局域网代理盒端口，\$0 无限窗口，零云端同步；即使在无 GPU Linux 下实测也能开箱正常渲染 WebGL，参考启动模板 `templates/camoufox_launch.example.py`）；
- **Chrome 扩展刚需兜底**：**Windows 原生 `AdsPower` 免费 2 窗口**（放 1–2 个最核心账号）。
