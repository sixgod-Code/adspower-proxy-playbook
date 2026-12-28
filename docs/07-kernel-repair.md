# 07 — Linux 内核修复：Profile 打不开报错 "lost or damaged"

## 7.1 故障症状

在 Linux 版 AdsPower Global 8.12.17 中点击打开任意 Profile，界面弹窗报错：

> `The profile may be lost or damaged, please try to reset and reopen it`

检查日志可确认典型特征：
- `~/.config/adspower_global/logs/main.log` 反复出现：
  ```text
  解压浏览器
  解压浏览器:Error: end of central directory record signature not found
  ```
- `~/.config/adspower_global/cwd_global/log/log.YYYY-MM-DD.log` 中出现 `_error` 以及内核下载记录：
  ```text
  [downloader]pointer len: 71
  SunBrowser-linux-158-20261125.zip__100
  ```

> **高危避坑警告：千万不要点击弹窗里的 Reset！**
> 实测日志表明，点击 Reset（`resetBrowser` / `重新生成浏览器`）会直接**删除 `cwd_global/chrome_<版本>` 目录**，然后再次尝试解压安装包内置的损坏 `chrome.zip`，导致死循环且会删掉你手动修复好的内核！

## 7.2 深度根因分析

经过对安装包、缓存分片与官方下载源的逐字节比对，该故障由**两个叠加原因**导致：

### 根因 A：官方 `.deb` 安装包内置 `chrome.zip` 被截断

- 路径：`/opt/AdsPower Global/resources/app.asar` 内的 `dist/static/browser/linux/chrome.zip`（约 158 MB）。
- 文件开头拥有合法的 ZIP Local File Header（`PK\x03\x04`），包含 `SunBrowser`、`chrome-sandbox`、`chromedriver` 等条目；
- 但最后一个条目数据超出文件末尾，**整个文件缺少 ZIP 中央目录（`PK\x01\x02`）与 EOCD 尾部签名（`PK\x05\x06`）**。
- 与原始 `.deb` 包直接解包比对字节完全一致，证实为发行包自带损坏，而非本机磁盘问题。

### 根因 B：在线分片下载缺片未合并

- 当内置解压失败后，AdsPower 会从官方 CDN 分片下载完整包（如 `SunBrowser-linux-158-20261125.zip`，共 71 片，每片 4 MiB，下载器每 3 片合并为一个 `_pointer_<a>_<b>.zip` 缓存文件）。
- 若下载中途进程退出或网络抖动，会出现缺失前序分片（例如仅存 `_pointer_30_32.zip` 至 `_pointer_69_70.zip`），但下载器仍错误记录 `__100`，最终既未生成完整 zip，也未解压出 `SunBrowser` 可执行文件。
- 结果导致 `cwd_global/chrome_158/` 目录里只剩 `update_version_key` 与 `browser_key_158` 两个标记文件，缺少核心可执行文件 `SunBrowser`。

## 7.3 一键自动化修复（推荐）

使用内置脚本 `scripts/repair_kernel.sh`（**离线纯 Python 检查 `app.asar` 截断，不联网下载第三方 npm 包；下载采用 `.part` 原子写入 + `content-length` / `content-md5` / `unzip -tq` 三重校验**）：

```bash
# 1. 只检查当前状态（正常返回退出码 0，需要修复返回 1）
bash scripts/repair_kernel.sh --check

# 2. 自动推断最新 kernel 版本与官方下载 URL 并执行无损修复
bash scripts/repair_kernel.sh

# 3. 也可显式指定版本、URL 或本地已下载好的完整 zip
bash scripts/repair_kernel.sh --kernel 158 --url "https://version-v2.adspower.net/software/browsers/chrome/20261125/SunBrowser-linux-158-20261125.zip"
bash scripts/repair_kernel.sh --kernel 158 --zip /path/to/SunBrowser-linux-158-20261125.zip
```

## 7.4 手动修复步骤（透明原理）

如需手工核验每一步，可按以下流程操作：

### 1. 获取官方下载地址

官方 URL 命名规律：
```text
https://version-v2.adspower.net/software/browsers/chrome/<发布日期>/SunBrowser-linux-<kernel版本>-<发布日期>.zip
```

从本地缓存或分片文件名反查当前所需版本号与日期：
```bash
grep -rhoaE 'https?://[A-Za-z0-9._/-]*SunBrowser-linux-[0-9]+-[0-9]{8}\.zip' ~/.config/adspower_global/ 2>/dev/null | sort -u
ls -la ~/.config/adspower_global/cwd_global/source/.browser/
```

### 2. 下载、校验并无损解压

```bash
mkdir -p ~/.cache/adspower-kernel && cd ~/.cache/adspower-kernel
URL="https://version-v2.adspower.net/software/browsers/chrome/20261125/SunBrowser-linux-158-20261125.zip"
ZIP="SunBrowser-linux-158-20261125.zip"

# 1. 下载到临时文件
curl -sSL --fail --max-time 1800 -o "${ZIP}.part" "$URL"

# 2. 核对响应头 content-length / content-md5 与本地文件
curl -sSIL --max-time 30 "$URL" | grep -iE 'content-length|content-md5'
stat -c %s "${ZIP}.part"
openssl md5 -binary "${ZIP}.part" | base64

# 3. 校验 ZIP 完整性后原子重命名
unzip -tq "${ZIP}.part"
mv -f "${ZIP}.part" "$ZIP"

# 4. 解压到临时目录并检查可执行文件
rm -rf extract && mkdir -p extract && unzip -q "$ZIP" -d extract
file extract/SunBrowser              # 应为 ELF 64-bit LSB ... x86-64
extract/chromedriver --version       # 确认对应内核版本

# 5. 无损覆盖复制到 chrome_158（保留 update_version_key 与 browser_key_158！）
cp -a extract/. ~/.config/adspower_global/cwd_global/chrome_158/
chmod +x ~/.config/adspower_global/cwd_global/chrome_158/SunBrowser

# 6. 同步写入缓存目录供 AdsPower 后续复用
cp -p "$ZIP" ~/.config/adspower_global/cwd_global/source/.browser/
```

## 7.5 关键注意事项与验收

- **务必保留标记文件**：`chrome_<ver>/update_version_key` 和 `chrome_<ver>/browser_key_<ver>` 用于让 AdsPower 识别已安装版本。使用 `cp -a extract/.` 覆盖即可保留它们，切勿先 `rm -rf chrome_<ver>`。
- **无需重启 AdsPower**：修复完成后，直接回到原生桌面 App 重新点击 Profile 的 **Open** 即可秒开（无需点 Reset）。
- **验证成功日志**：
  ```bash
  ls -lh ~/.config/adspower_global/cwd_global/chrome_*/SunBrowser
  grep -E '启动浏览器|Open status' ~/.config/adspower_global/cwd_global/log/log.$(date +%F).log | tail -20
  ```
  看到 `[Open status]: <profile_id>_success` 即表示内核修复彻底完成。
