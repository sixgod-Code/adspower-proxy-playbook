# 02 — 账号登录、Web 版与原生 App 差异及会话保护

> 本文所有示例均使用 `<account-email>` 占位，切勿在文档、日志或提交记录中写入真实邮箱或密码。

## 2.1 Web 版 vs 原生桌面 App

| 功能 | Web 管理后台（`https://app.adspower.com`） | 原生桌面 App |
|---|---|---|
| 外观特征 | 浏览器标签页，带地址栏 | 窗口标题 `AdsPower Browser \| 8.12.17 \| 2.9.2.0`，有 File/Edit/Window/Help 菜单，无地址栏 |
| 管理代理与 Profile | 支持 | 支持 |
| 启动 Profile 浏览器 | **不支持**（提示 `Open a browser function requires the use of software in AdsPower`） | 支持 |
| 浏览器密码管理器自动填充 | 支持 | 不支持（需在原生窗口直接输入） |

实操建议：
- 代理添加、Profile 命名等配置工作在 Web 版或原生 App 中均可完成；
- **启动 Profile 与验证出口 IP 必须切回原生桌面 App**。

## 2.2 原生 App 登录步骤

1. 按 `docs/01-environment.md` 启动原生 App。
2. 如已处于登录态，直接进入 **Profiles** 列表即可，无需重新登录。
3. 如停留在登录页，输入 `<account-email>` 和密码，并勾选 **Remember password**（避免每次重启重复输入）。
4. 建议先核对自己的密码管理器是否已有记录，避免不必要的密码重置。

## 2.3 忘记密码与重置注意事项

仅在确认需要重置时操作：

1. 在浏览器访问 `https://app.adspower.com/forgetpassword`，输入 `<account-email>` 获取邮箱验证码。
2. **验证码有效期为 5 分钟**，请及时填写。
3. 新密码需满足规则：**8–20 个字符，且同时包含数字、大写字母与小写字母**。
4. 重置完成后在原生 App 用新密码登录并勾选 **Remember password**，并同步更新你自己的密码管理器条目。

## 2.4 会话目录安全红线

- **不要删除 `~/.config/adspower_global`**（否则会清除登录会话与本地浏览器配置）。
- **不要读取、复制或外传** `~/.config/adspower_global` 下的 `Cookies`、`Local Storage` 等目录内容。
- 切勿在聊天记录、Shell 历史或 Git 仓库中留下密码、验证码或恢复短语。
