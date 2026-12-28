# 05 — 并发端口测活与生成 AdsPower 批量导入文件

## 5.1 测试原理

对每个本地监听端口，通过 SOCKS5（使用 `--socks5-hostname` 让代理端解析域名，防止本机 DNS 污染或泄漏）请求 IP 归属地接口：

```bash
curl -sS --socks5-hostname 127.0.0.1:20001 --max-time 20 https://ipinfo.io/json
```

判定与容错策略：
- **主备接口**：优先访问 `https://ipinfo.io/json`，失败或空结果时回退 `http://ip-api.com/json/?fields=status,query,country,countryCode,city,isp`（严格校验 `status != fail`，并统一提取两字母国家码 `countryCode`）。
- **并发与重试**：默认 `MAX_JOBS=8` 控制并发防止触发限流；每端口独立临时文件写入，零并发写竞争；首轮失败的端口自动重试 1 次。
- **自动剔除**：两次均失败的端口自动从 `adspower-import.txt` 中排除。
- **自动发现端口**：无需手动维护 `PORT_START`/`PORT_END`，`test_ports.sh` 会直接从 `mihomo_multiport.yaml` 的 `listeners` 中读取全部待测端口。

## 5.2 运行测试与生成导入文件

```bash
# 方式 1：分步执行
PROXY_DIR=~/adspower-proxies bash scripts/test_ports.sh
python3 scripts/make_import.py --dir ~/adspower-proxies

# 方式 2：一键流水线（生成配置 → 启动/重载 mihomo → 并发测活 → 生成导入文件与报告）
PROXY_DIR=~/adspower-proxies bash scripts/run_proxy_pipeline.sh

# 如修改了 tier1.yaml，强制重新生成配置并自动重载 mihomo：
PROXY_DIR=~/adspower-proxies REGENERATE=1 bash scripts/run_proxy_pipeline.sh
```

`test_ports.sh` 输出的 `test_raw.tsv` 列定义：

```text
端口  第几次尝试  结果(ok/fail)  总耗时(秒)  出口IP|国家码|城市|ISP
```

`make_import.py` 生成产物：
- `adspower-import.txt`：仅包含可用端口，自动剥离节点名前置国旗 emoji、尾部倍率标记（如 `[0.5]`）以及可能破坏格式的花括号 `{}`，格式为 `socks5://127.0.0.1:PORT{REGION-节点名}`。
- `test-results.md`：中文测试报告表，**默认隐藏出口 IP（显示 `<hidden>`）**，方便直接脱敏留档；仅限本机排查时可追加 `--show-exit-ip`。

## 5.3 批量导入文件示例

```text
socks5://127.0.0.1:20001{HK-HOME-01}
socks5://127.0.0.1:20002{TW-ISP-01}
socks5://127.0.0.1:20003{TW-ISP-02}
```

> 本地端口仅绑定 `127.0.0.1` 且无认证，因此 URL 中无需 `user:pass@`。

## 5.4 脱敏测试报告示例

| 端口 | 节点 | 状态 | 出口 IP | 国家 / 城市 | 耗时 (s) | 备注 |
|---|---|---|---|---|---|---|
| 20001 | HK HK-HOME-01 | 可用 | `<hidden>` | HK / Hong Kong | 1.14 | |
| 20002 | TW TW-ISP-01 | 可用 | `<hidden>` | TW / Taipei | 1.34 | |
| 20003 | TW TW-ISP-02 | 失败（重试仍失败） | - | - | 3.40 | `fail(rc=52)`（上游在 TLS 握手阶段断开） |

## 5.5 失败端口的进一步诊断

```bash
# 查看 SOCKS5 握手是否成功，判断是本地问题还是上游节点故障
curl -v --socks5-hostname 127.0.0.1:20003 --max-time 15 https://api.ipify.org
# 对比同一端口的 HTTP 代理通道
curl -v -x http://127.0.0.1:20003 --max-time 15 https://api.ipify.org
```

若 `curl -v` 显示 `SOCKS5 request granted` 后在 TLS 握手阶段报 `unexpected eof` / `Empty reply from server`（`rc=52` 或 `rc=35`），说明本地 mihomo 正常，问题出在上游节点本身，应更换备用节点。

## 5.6 定期复测建议

上游节点的可用性会随时间波动。建议：
- 每次批量导入 AdsPower 或发现某个 Profile 突然无法联网时，先重新运行 `test_ports.sh` 或单独测试对应端口；
- 若某 Profile 绑定的端口失效，可切换至同地区其他可用端口，并同步更新 Profile 名称中的端口号。
