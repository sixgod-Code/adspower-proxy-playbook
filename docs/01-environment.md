# 01 — Linux 环境与 AdsPower Global 8.12.17 安装

## 1.1 系统与依赖

- **实测系统**：Debian 12 / 13（x86-64）或 Ubuntu 22.04+，桌面环境 Xfce / GNOME / X11（远程桌面如 VNC / Xrdp 需确认 `DISPLAY`，例如 `:0` 或 `:9`）。
- **基础命令行依赖**：
  ```bash
  sudo apt update
  sudo apt install -y git python3 python3-yaml curl unzip openssl iproute2 file gzip
  ```
- **安装 `mihomo` 二进制**（自动适配 `x86_64` 与 `aarch64` / ARM64，推荐放到 `~/.local/bin/mihomo`）：
  ```bash
  mkdir -p ~/.local/bin
  case "$(uname -m)" in
    x86_64)  MIHOMO_ARCH="amd64" ;;
    aarch64) MIHOMO_ARCH="arm64" ;;
    *) echo "不支持的架构：$(uname -m)" >&2; exit 1 ;;
  esac
  MIHOMO_VER=$(curl -fsSL https://api.github.com/repos/MetaCubeX/mihomo/releases/latest | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])')
  curl -fSL -o /tmp/mihomo.gz "https://github.com/MetaCubeX/mihomo/releases/download/${MIHOMO_VER}/mihomo-linux-${MIHOMO_ARCH}-${MIHOMO_VER}.gz"
  gunzip -c /tmp/mihomo.gz > ~/.local/bin/mihomo
  chmod +x ~/.local/bin/mihomo
  rm -f /tmp/mihomo.gz
  ~/.local/bin/mihomo -v
  ```
  如已安装在其他路径，运行脚本时可通过环境变量 `MIHOMO_BIN=/path/to/mihomo` 指定。

## 1.2 安装 AdsPower Global（Linux .deb）

从 AdsPower 官网下载 Linux x64 安装包（例如 `AdsPower-Global-8.12.17-x64.deb`）：

```bash
sudo apt install ./AdsPower-Global-8.12.17-x64.deb
# 查看已安装版本
dpkg -l | grep -i adspower
# 期望输出类似：ii  adspower-global   8.12.17   amd64
```

## 1.3 安装路径说明

| 路径 | 说明 |
|---|---|
| `/opt/AdsPower Global/adspower_global` | Electron 主程序 |
| `/opt/AdsPower Global/resources/app.asar` | 应用资源包，内含 `dist/static/browser/linux/chrome.zip`（**8.12.17 Linux 安装包中此内置包被截断**，详见 `docs/07-kernel-repair.md`） |
| `/usr/share/applications/adspower_global.desktop` | 桌面启动项 |

## 1.4 配置与数据目录（`~/.config/adspower_global/`）

| 子路径 | 说明 |
|---|---|
| `logs/main.log`、`logs/main.old.log` | Electron 主进程日志。内核解压失败 `解压浏览器:Error: end of central directory record signature not found` 记录于此 |
| `cwd_global/` | 应用核心数据目录（日志中称 `softPath`） |
| `cwd_global/chrome_<版本>/` | SunBrowser 内核目录（如 `chrome_158/`）。正常应含可执行文件 `SunBrowser`；损坏时往往只剩 `update_version_key` 和 `browser_key_<版本>` |
| `cwd_global/lib/` | 本地服务代码 |
| `cwd_global/log/log.YYYY-MM-DD.log` | 本地服务运行日志：Profile 启动队列状态、内核下载分片进度（`[downloader]pointer len: 71`） |
| `cwd_global/source/.browser/` | 内核分片下载缓存（`SunBrowser-linux-158-<日期>.zip_pointer_<a>_<b>.zip`）与完整 zip 缓存 |
| `cwd_global/source/cache/` | 各 Profile 浏览器缓存 |
| `Cookies`、`Local Storage` 等 | 登录会话数据，**切勿删除或外传** |

只查看目录结构（不读取敏感内容）：

```bash
ls -la ~/.config/adspower_global/
find ~/.config/adspower_global/cwd_global -maxdepth 3 -printf '%M %s %TY-%Tm-%Td %TH:%TM %p\n' | sort -k5
```

## 1.5 启动与重启原生 App

```bash
# 确认当前是否已在运行
pgrep -af 'adspower_global' | grep -v -- '--type'

# 在当前桌面 DISPLAY 上后台启动（本地桌面一般为 :0，远程桌面请先 echo "$DISPLAY"）
DISPLAY="${DISPLAY:-:0}" nohup "/opt/AdsPower Global/adspower_global" > /tmp/adspower-launch.log 2>&1 &
```

如需重启（重启不会清除登录态，**切勿删除 `~/.config/adspower_global`**）：

```bash
pkill -TERM -f '^/opt/AdsPower Global/adspower_global$' || true
sleep 3
DISPLAY="${DISPLAY:-:0}" nohup "/opt/AdsPower Global/adspower_global" > /tmp/adspower-launch.log 2>&1 &
```

> 提示：无头/容器化桌面日志中常见的 `Failed to connect to socket /run/dbus/system_bus_socket` 通常为噪声，不影响使用；若 GPU 进程崩溃导致闪退，可附加 `--disable-gpu` 参数启动。

## 1.6 确认当前窗口是原生 App（不是 Web 版）

原生桌面窗口特征：
1. 窗口标题包含版本号，例如 **`AdsPower Browser | 8.12.17 | 2.9.2.0`**；
2. 顶部有 **File / Edit / Window / Help** 菜单栏；
3. **没有浏览器地址栏和标签页**。

命令行检查窗口标题（需安装 `wmctrl`）：

```bash
DISPLAY="${DISPLAY:-:0}" wmctrl -l
```

如果窗口顶部有地址栏 `app.adspower.com`，说明打开的是网页管理后台（Web 版），无法直接启动 Profile 浏览器（详见 `docs/02-accounts-login.md`）。
