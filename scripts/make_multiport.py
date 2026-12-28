#!/usr/bin/env python3
"""
make_multiport.py — 由 Clash/mihomo 节点配置（tier1.yaml）生成本地多端口 mihomo 配置。

特性：
  * 每个节点映射到一个独立的本机 mixed（HTTP + SOCKS5）端口，仅监听 127.0.0.1；
  * 默认 allow-lan: false，兜底规则采用 Fail-Closed（MATCH,REJECT），防止配置失误泄漏本机 IP；
  * 支持从 tier1.txt 读取已分配端口映射，或直接从 YAML 自动分配端口（支持正则筛选与同服务器去重）；
  * 输出文件以 0600 权限原子写入，不向终端打印任何服务器地址、密码或 UUID。

用法：
  # 方式 1：按 tier1.txt 中已分配的端口生成
  python3 make_multiport.py --src tier1.yaml --tier1-txt tier1.txt --out mihomo_multiport.yaml

  # 方式 2：仅用 YAML，从 20001 起自动分配端口（可选去重与正则过滤）
  python3 make_multiport.py --src tier1.yaml --out mihomo_multiport.yaml --start-port 20001 --dedup-server

  # 方式 3：局域网独立代理盒模式（如 ARM64 小主机 / LXC，强制带账密鉴权 + warning 护盘日志）
  python3 make_multiport.py --src tier1.yaml --out mihomo_multiport.yaml --listen 192.0.2.50 --auth user:pass --log-level warning

  # 额外输出端口映射表（供 make_import.py 识别地区和备注）
  python3 make_multiport.py ... --map-out port-map.tsv
"""
import argparse
import os
import re
import sys
import tempfile

try:
    import yaml
except ImportError:
    sys.exit("需要 PyYAML：请先安装 pip install pyyaml 或系统包 python3-yaml")

PORT_RE = re.compile(r"127\.0\.0\.1:(\d{2,5})")
SEP_CELL_RE = re.compile(r"^:?-{2,}:?$")

REGION_RULES = [
    ("HK", re.compile(r"(?:\bHK\b|香港|Hong\s*Kong)", re.IGNORECASE)),
    ("TW", re.compile(r"(?:\bTW\b|台湾|台灣|Taiwan)", re.IGNORECASE)),
    ("JP", re.compile(r"(?:\bJP\b|日本|东京|東京|大阪|Japan)", re.IGNORECASE)),
    ("KR", re.compile(r"(?:\bKR\b|韩国|韓國|首尔|首爾|Korea)", re.IGNORECASE)),
    ("SG", re.compile(r"(?:\bSG\b|新加坡|狮城|獅城|Singapore)", re.IGNORECASE)),
    ("US", re.compile(r"(?:\bUS\b|美国|美國|洛杉矶|西雅图|圣何塞|纽约|United\s*States)", re.IGNORECASE)),
    ("UK", re.compile(r"(?:\b(?:UK|GB)\b|英国|英國|伦敦|倫敦|United\s*Kingdom)", re.IGNORECASE)),
    ("DE", re.compile(r"(?:\bDE\b|德国|德國|法兰克福|Germany)", re.IGNORECASE)),
    ("MY", re.compile(r"(?:\bMY\b|马来|馬來|吉隆坡|Malaysia)", re.IGNORECASE)),
    ("PH", re.compile(r"(?:\bPH\b|菲律宾|菲律賓|马尼拉|Philippines)", re.IGNORECASE)),
    ("NL", re.compile(r"(?:\bNL\b|荷兰|荷蘭|阿姆斯特丹|Netherlands)", re.IGNORECASE)),
    ("FR", re.compile(r"(?:\bFR\b|法国|法國|巴黎|France)", re.IGNORECASE)),
    ("CA", re.compile(r"(?:\bCA\b|加拿大|多伦多|温哥华|Canada)", re.IGNORECASE)),
    ("AU", re.compile(r"(?:\bAU\b|澳洲|澳大利亚|悉尼|Australia)", re.IGNORECASE)),
]


def infer_region(node_name: str) -> str:
    for code, pat in REGION_RULES:
        if pat.search(node_name or ""):
            return code
    return ""


def validate_port(port: int) -> None:
    if not (1024 <= port <= 65535):
        sys.exit(f"端口号超出安全范围（需在 1024-65535 之间）：{port}")


def parse_auth(auth_str: str):
    if not auth_str:
        return None
    if ":" not in auth_str:
        sys.exit("--auth 格式错误，需为 username:password")
    user, pwd = auth_str.split(":", 1)
    if not user or not pwd:
        sys.exit("--auth 用户名和密码均不能为空")
    return {"username": user, "password": pwd}


def validate_listen(listen: str, auth_entry) -> str:
    addr = (listen or "").strip()
    if not addr or addr in ("0.0.0.0", "::", "[::]", "*"):
        sys.exit(f"安全拦截：禁止监听通配地址 '{addr}'，请指定 127.0.0.1 或具体内网 IP")
    if addr != "127.0.0.1" and not auth_entry:
        sys.exit("安全拦截：监听非 127.0.0.1 地址时必须通过 --auth username:password 启用认证")
    return addr


def parse_tier1_txt(path: str):
    """返回 [(port, region, node_name)]，兼容普通竖线表与 Markdown 表格，按端口排序。"""
    rows = []
    with open(path, encoding="utf-8") as f:
        for raw_line in f:
            line = raw_line.strip()
            if "|" not in line:
                continue
            trimmed = line.strip("|")
            cols = [c.strip() for c in trimmed.split("|")]
            if len(cols) < 6:
                continue
            if cols[0] in ("节点", "Node") or all(SEP_CELL_RE.match(c) for c in cols[:6] if c):
                continue
            name, region, local = cols[0], cols[1], cols[5]
            if "未单独分配" in local:
                continue
            m = PORT_RE.search(local)
            if not m:
                continue
            port = int(m.group(1))
            validate_port(port)
            rows.append((port, region or infer_region(name), name))
    rows.sort(key=lambda r: r[0])
    return rows


def atomic_write_yaml(path: str, cfg: dict) -> None:
    out_dir = os.path.dirname(os.path.abspath(path))
    os.makedirs(out_dir, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(prefix=".mihomo_cfg_", suffix=".tmp", dir=out_dir)
    try:
        try:
            os.chmod(tmp_path, 0o600)
        except OSError:
            pass
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as f:
            yaml.safe_dump(cfg, f, allow_unicode=True, sort_keys=False)
        os.replace(tmp_path, path)
        try:
            os.chmod(path, 0o600)
        except OSError:
            pass
    except Exception:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)
        raise


def build_mapping(proxies, tier1_txt=None, start_port=20001, include_regex=None, exclude_regex=None, dedup_server=False):
    names = []
    seen_names = set()
    for p in proxies:
        n = p.get("name")
        if not n:
            sys.exit("tier1.yaml 中存在缺少 name 字段的节点")
        if n in seen_names:
            sys.exit(f"tier1.yaml 中存在重复节点名：{n}")
        seen_names.add(n)
        names.append(n)

    if tier1_txt:
        rows = parse_tier1_txt(tier1_txt)
        if not rows:
            sys.exit(f"未能从 {tier1_txt} 解析出有效端口映射")
        missing = [n for _, _, n in rows if n not in seen_names]
        if missing:
            sys.exit("tier1.txt 中的以下节点在 YAML 中不存在：" + ", ".join(missing))
        mapping = rows
    else:
        inc_re = re.compile(include_regex) if include_regex else None
        exc_re = re.compile(exclude_regex) if exclude_regex else None
        seen_endpoints = set()
        mapping = []
        port = start_port
        for p in proxies:
            name = p["name"]
            if inc_re and not inc_re.search(name):
                continue
            if exc_re and exc_re.search(name):
                continue
            if dedup_server:
                ep = (str(p.get("server", "")).strip().lower(), str(p.get("port", "")).strip())
                if ep[0] and ep in seen_endpoints:
                    continue
                if ep[0]:
                    seen_endpoints.add(ep)
            validate_port(port)
            mapping.append((port, infer_region(name), name))
            port += 1

    if not mapping:
        sys.exit("筛选后没有可分配端口的节点")

    ports = [p for p, _, _ in mapping]
    if len(set(ports)) != len(ports):
        sys.exit("存在重复端口号，请检查 tier1.txt 或参数")
    return mapping


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--src", required=True, help="输入节点配置 YAML（含 proxies 字段）")
    ap.add_argument("--out", required=True, help="输出 mihomo 多端口配置文件路径")
    ap.add_argument("--tier1-txt", help="可选：节点清单 tier1.txt，用于读取已分配的端口映射")
    ap.add_argument("--start-port", type=int, default=20001, help="未指定 tier1.txt 时的起始端口（默认 20001）")
    ap.add_argument("--include-regex", help="仅保留节点名匹配此正则的节点（未指定 tier1.txt 时生效）")
    ap.add_argument("--exclude-regex", help="排除节点名匹配此正则的节点（未指定 tier1.txt 时生效）")
    ap.add_argument("--dedup-server", action="store_true", help="按 server:port 去重（未指定 tier1.txt 时生效）")
    ap.add_argument(
        "--fallback-rule",
        choices=("REJECT", "DIRECT"),
        default="REJECT",
        help="兜底规则，默认 REJECT（Fail-Closed，防止未绑定 proxy 的流量泄漏本机 IP）",
    )
    ap.add_argument(
        "--force-ipv4",
        action="store_true",
        help="为所有输出节点写入 ip-version: ipv4，缓解双栈节点访问 Cloudflare 等站点时漂移到异地 IPv6 机房的问题",
    )
    ap.add_argument(
        "--listen",
        default="127.0.0.1",
        help="监听地址，默认 127.0.0.1；若指定局域网 IP（代理盒模式），必须同时传入 --auth",
    )
    ap.add_argument(
        "--auth",
        help="可选：为每个 listener 配置鉴权（格式 username:password）；当 --listen 非 127.0.0.1 时必填",
    )
    ap.add_argument(
        "--log-level",
        choices=("silent", "error", "warning", "info", "debug"),
        default="info",
        help="mihomo 日志级别，默认 info（eMMC/TF 卡小主机推荐 warning 减少写入）",
    )
    ap.add_argument("--map-out", help="可选：写出端口映射 TSV（port, region, node）")
    args = ap.parse_args()

    validate_port(args.start_port)
    auth_entry = parse_auth(args.auth)
    listen_addr = validate_listen(args.listen, auth_entry)
    with open(args.src, encoding="utf-8") as f:
        src = yaml.safe_load(f) or {}
    proxies = src.get("proxies") or []
    if not proxies:
        sys.exit(f"{args.src} 中没有 proxies 列表")

    mapping = build_mapping(
        proxies=proxies,
        tier1_txt=args.tier1_txt,
        start_port=args.start_port,
        include_regex=args.include_regex,
        exclude_regex=args.exclude_regex,
        dedup_server=args.dedup_server,
    )

    out_proxies = proxies
    if args.force_ipv4:
        out_proxies = []
        for p in proxies:
            item = dict(p)
            item["ip-version"] = "ipv4"
            out_proxies.append(item)

    listeners = []
    for port, _, name in mapping:
        item = {
            "name": f"port-{port}",
            "type": "mixed",
            "port": port,
            "listen": listen_addr,
            "proxy": name,
        }
        if auth_entry:
            item["users"] = [dict(auth_entry)]
        listeners.append(item)

    cfg = {
        "allow-lan": False,
        "mode": "rule",
        "log-level": args.log_level,
        "ipv6": False,
        "hosts": src.get("hosts", {}) or {},
        "proxies": out_proxies,
        "listeners": listeners,
        "rules": [f"MATCH,{args.fallback_rule}"],
    }

    atomic_write_yaml(args.out, cfg)

    lines = [f"{port}\t{region}\t{name}" for port, region, name in mapping]
    auth_note = "，已启用认证" if auth_entry else ""
    print(f"已写出 {args.out}：{len(listeners)} 个 listener（{listen_addr}，mixed{auth_note}），共 {len(proxies)} 个节点")
    print("port\tregion\tnode")
    print("\n".join(lines))
    if args.map_out:
        map_dir = os.path.dirname(os.path.abspath(args.map_out))
        os.makedirs(map_dir, exist_ok=True)
        with open(args.map_out, "w", encoding="utf-8", newline="\n") as f:
            f.write("port\tregion\tnode\n" + "\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
