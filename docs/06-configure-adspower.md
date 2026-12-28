# 06 — 在 AdsPower 中批量导入代理并配置 Profile

> 本节为 AdsPower GUI 操作步骤。操作前请先确认本地 mihomo 正在运行。

## 6.1 导入前检查

```bash
pgrep -af mihomo
ss -ltn | grep -E '127\.0\.0\.1:20[0-9]{3}'
cat ~/adspower-proxies/adspower-import.txt
```

并确认已打开 **AdsPower 原生桌面 App**（`docs/01-environment.md` 第 1.6 节）。

## 6.2 批量添加代理

1. 在左侧导航栏点击 **Proxies**。
2. 点击 **Add proxy**，选择批量添加（多行文本模式）。
3. 将 `~/adspower-proxies/adspower-import.txt` 的内容整段粘贴进去，每行格式：
   ```text
   socks5://127.0.0.1:PORT{remark}
   ```
   `{...}` 中的文本会被 AdsPower 自动识别为该条代理的 Remark（备注）。
4. 核对解析结果：Proxy Type 为 **Socks5**，Host 为 `127.0.0.1`，Port 为对应本地端口。
5. 点击 **Check proxy** 验证连通性与识别出的出口国家。
6. 点击保存。

> 若个别版本未识别批量格式，可逐条手动添加：Proxy Type = `Socks5`，Host = `127.0.0.1`，Port = `200xx`，用户名和密码留空，Remark 填 `REGION-节点名`。

## 6.3 绑定代理到 Profile 与命名建议

1. 进入 **Profiles** 列表，新建或编辑目标 Profile。
2. 在代理设置中选择 **Saved proxies**（已保存的代理），挑选对应的 `127.0.0.1:PORT` 条目。
3. **推荐 Profile 命名规范**：`REGION-PORT` 或 `REGION-序号-PORT`（例如 `HK-20001`、`TW-01-20002`），一眼就能核对当前 Profile 走哪条线路和端口。
4. **防指纹/防泄露关键选项**（强烈建议同时检查，深度避坑见 `docs/11-ip-and-fingerprint-audit.md`）：
   - **WebRTC**：优先设为「替换（Replace，基于代理 IP）」或「禁用」（比 `Proxy UDP` 更不易受上游 UDP 丢包影响）；
   - **时区（Timezone）**：设为「基于 IP 自动匹配」；
   - **地理位置（Geolocation）**：设为「基于 IP 自动匹配」或「询问/禁用」；
   - **语言（Language）**：按目标地区或「基于 IP 自动匹配」配置；
   - **指纹一致性**：保持「随机指纹 = 关闭」，避免每次启动变更环境；确保操作系统、核数（`4/8/12/16`）、显卡与字体数量合理协调。
5. 保存 Profile。

> 提示：AdsPower Free 套餐通常仅包含有限个 Profile 配额（例如 2 个）；多余的可用代理端口可保存在 Proxies 列表中作为热备切换。

## 6.4 关于 Local API（实测记录）

在 AdsPower Global 8.12.17 Linux 版中实测发现：

```bash
curl -sS --noproxy '*' -i --max-time 5 http://127.0.0.1:50325/status
# 常见默认端口 50325 可能未监听

curl -sS --noproxy '*' -i --max-time 5 http://127.0.0.1:20725/status
# 实际内部服务可能监听在 20725，未授权请求返回 HTTP 401 Unauthorized
```

- Free 套餐或未启用 API 密钥时，Local API 返回 `401 Unauthorized` 属于正常权限控制；
- **安全边界**：不要尝试从本地存储、Cookie 或逆向二进制中提取凭证绕过 401；直接使用原生 GUI 完成导入和配置即可。
