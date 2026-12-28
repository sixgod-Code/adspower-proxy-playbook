# 本地多端口代理测试报告（AdsPower）

- 生成时间：YYYY-MM-DD HH:MM（本机时间）
- 测试方式：`curl --socks5-hostname 127.0.0.1:PORT` -> `https://ipinfo.io/json`（回退 `http://ip-api.com/json`），失败自动重试 1 次。
- 出口 IP 策略：已隐藏（可安全归档）

| 端口 | 节点 | 状态 | 出口 IP | 国家 / 城市 | 耗时 (s) | 备注 |
|---|---|---|---|---|---|---|
| 20001 | HK HK-HOME-01 | 可用 | <hidden> | HK / Hong Kong | 1.10 | |
| 20002 | TW TW-ISP-01 | 可用 | <hidden> | TW / Taipei | 1.30 | |
| 20003 | TW TW-ISP-02 | 失败（重试仍失败） | - | - | 3.40 | fail(rc=52) |

可用：2 / 3。不可用端口：20003（已从 adspower-import.txt 自动剔除）。
