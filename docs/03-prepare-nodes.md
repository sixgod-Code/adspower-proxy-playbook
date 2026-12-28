# 03 — 准备节点文件（tier1.yaml 与可选 tier1.txt）

## 3.1 目录与文件约定

推荐将节点配置与运行产物统一放在工作目录 `~/adspower-proxies/`（所有脚本均支持通过环境变量 `PROXY_DIR` 自定义目录）：

| 文件 | 必需？ | 说明 | 安全等级 |
|---|---|---|---|
| `tier1.yaml` | **必需** | 标准 Clash / mihomo 格式节点文件（含 `proxies:`，可选含 `hosts:`） | **高敏：含服务器地址与凭据，权限 600，绝不提交 Git** |
| `tier1.txt` | 可选 | 人工/脚本整理好的节点清单与固定端口映射表 | **中敏：含出口 IP，勿外传、勿提交 Git** |
| `mihomo_multiport.yaml` | 自动生成 | 由 `scripts/make_multiport.py` 生成的本地多端口配置 | **高敏：含凭据，权限 600，绝不提交 Git** |

> 为什么需要本地 mihomo 转换？
> AdsPower 原生代理设置仅支持 `HTTP` / `HTTPS` / `SOCKS5`，不支持直接填入 `SS`、`AnyTLS`、`VLESS`、`Hysteria2`、`Trojan` 等现代协议。通过本地 mihomo 将每个节点映射为独立的 `127.0.0.1:20001+` `mixed`（HTTP + SOCKS5）端口，即可实现每个指纹浏览器 Profile 独占一个干净出口。

## 3.2 `tier1.yaml` 格式要求

```yaml
proxies:
  - name: "HK-HOME-01"
    type: anytls                 # 支持 mihomo 兼容的全部协议（ss / anytls / vless / trojan / hy2 等）
    server: NODE_SERVER_PLACEHOLDER_1
    port: 443
    password: PASSWORD_PLACEHOLDER
    sni: SNI_PLACEHOLDER
    udp: true
  - name: "TW-ISP-01"
    type: ss
    server: NODE_SERVER_PLACEHOLDER_2
    port: 443
    cipher: CIPHER_PLACEHOLDER
    password: PASSWORD_PLACEHOLDER
    udp: true

hosts:                           # 可选：当节点域名依赖自定义静态解析时保留
  node-a.example.invalid: 192.0.2.10
```

只查看节点结构、**不泄露服务器地址与密码**的检查命令：

```bash
python3 - <<'PY'
import os, yaml
path = os.path.expanduser("~/adspower-proxies/tier1.yaml")
d = yaml.safe_load(open(path, encoding="utf-8")) or {}
print("top-level keys:", list(d))
print("proxies:", len(d.get("proxies", [])))
print("hosts:", len(d.get("hosts", {})))
for p in d.get("proxies", []):
    print(f"{p.get('type', '?'):<10} | {p.get('name', '?')}")
PY
```

## 3.3 `tier1.txt` 格式要求（可选）

如果你已经提前完成节点筛选与出口 IP 去重，并希望每个节点绑定**固定的本地端口号**，可放置 `tier1.txt`（脱敏示例见 `templates/tier1.example.txt`）：

```text
节点 | 地区 | 协议 | 出口IP | ISP | 本地代理(HTTP/SOCKS5)
HK-HOME-01 | HK | anytls | EXIT_IP_PLACEHOLDER_1 | ISP_PLACEHOLDER | 127.0.0.1:20001
TW-ISP-DUP | TW | ss     | EXIT_IP_PLACEHOLDER_2 | ISP_PLACEHOLDER | 未单独分配，同出口IP见 127.0.0.1:20002
TW-ISP-01  | TW | ss     | EXIT_IP_PLACEHOLDER_2 | ISP_PLACEHOLDER | 127.0.0.1:20002
```

解析规则：
- 同时兼容纯文本竖线表（`a | b | c`）与标准 Markdown 表格（`| a | b | c |`）；
- 第 6 列包含 `127.0.0.1:PORT` 时分配该固定端口；包含 `未单独分配` 时自动跳过（避免同出口 IP 重复开端口）；
- 如果没有 `tier1.txt`，直接省略即可，`make_multiport.py` 会从 `--start-port`（默认 `20001`）起自动分配端口，并支持 `--dedup-server` 去重与 `--include-regex` / `--exclude-regex` 过滤。

## 3.4 权限加固

放入节点文件后立即收紧权限：

```bash
chmod 700 ~/adspower-proxies
chmod 600 ~/adspower-proxies/tier1.yaml
```
