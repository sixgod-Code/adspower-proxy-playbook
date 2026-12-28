#!/usr/bin/env python3
"""
make_import.py — 根据 test_ports.sh 的测试结果生成：
  * adspower-import.txt  仅包含可用端口，每行 socks5://127.0.0.1:PORT{REGION-节点名}
  * test-results.md      中文测试报告表（默认隐藏出口 IP，适合脱敏留档）

用法：
  python3 make_import.py --dir ~/adspower-proxies
  python3 make_import.py --raw test_raw.tsv --tier1 tier1.txt --out-dir .
  python3 make_import.py --raw test_raw.tsv --port-map port-map.tsv --out-dir .
  python3 make_import.py --dir ~/adspower-proxies --show-exit-ip   # 仅本机查看，勿外传
"""
import argparse
import datetime
import os
import re
import sys
from urllib.parse import quote

PORT_RE = re.compile(r"127\.0\.0\.1:(\d{2,5})")
FLAG_RE = re.compile(r"^[\U0001F1E6-\U0001F1FF\s]+")
MULT_RE = re.compile(r"\s*\[[0-9.]+x?\]\s*$", re.IGNORECASE)
SEP_CELL_RE = re.compile(r"^:?-{2,}:?$")


def clean_name(name: str) -> str:
    name = FLAG_RE.sub("", name or "").strip()
    name = MULT_RE.sub("", name).strip()
    return name


def sanitize_remark(remark: str) -> str:
    """清理可能破坏 AdsPower {remark} 导入格式的字符。"""
    s = (remark or "").replace("{", "(").replace("}", ")")
    s = re.sub(r"[\r\n\t]+", " ", s)
    s = re.sub(r"\s{2,}", " ", s).strip()
    return s


def md_escape(val: str) -> str:
    return str(val).replace("|", "\\|").replace("\r", " ").replace("\n", " ")


def parse_tier1(path: str):
    """返回 {port: (region, clean_node_name, expected_exit_ip)}，兼容普通表和 Markdown 表。"""
    mapping = {}
    if not path or not os.path.exists(path):
        return mapping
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
            local = cols[5]
            if "未单独分配" in local:
                continue
            pm = PORT_RE.search(local)
            if pm:
                mapping[int(pm.group(1))] = (cols[1], clean_name(cols[0]), cols[3])
    return mapping


def parse_port_map(path: str):
    """解析 make_multiport.py --map-out 生成的 TSV（port\tregion\tnode）。"""
    mapping = {}
    if not path or not os.path.exists(path):
        return mapping
    with open(path, encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 3 or not parts[0].isdigit():
                continue
            mapping[int(parts[0])] = (parts[1].strip(), clean_name(parts[2]), "")
    return mapping


def parse_raw(path: str):
    """返回 {port: [attempt_dict, ...]}。"""
    res = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 4 or not parts[0].isdigit():
                continue
            port = int(parts[0])
            info = parts[4].split("|") if len(parts) > 4 and parts[4] else []
            res.setdefault(port, []).append({
                "attempt": parts[1],
                "ok": parts[2] == "ok",
                "result": parts[2],
                "time": parts[3],
                "ip": info[0] if len(info) > 0 else "",
                "country": info[1] if len(info) > 1 else "",
                "city": info[2] if len(info) > 2 else "",
                "org": info[3] if len(info) > 3 else "",
            })
    return res


def fmt_time(t: str) -> str:
    try:
        return f"{float(t):.2f}"
    except (TypeError, ValueError):
        return str(t)


def main():
    default_dir = os.environ.get("PROXY_DIR", os.path.join(os.path.expanduser("~"), "adspower-proxies"))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--dir", default=default_dir, help=f"工作目录（默认 {default_dir}）")
    ap.add_argument("--raw", help="test_raw.tsv 路径，默认 <dir>/test_raw.tsv")
    ap.add_argument("--tier1", help="tier1.txt 路径，默认 <dir>/tier1.txt")
    ap.add_argument("--port-map", help="可选：make_multiport.py 生成的 port-map.tsv，默认 <dir>/port-map.tsv")
    ap.add_argument("--out-dir", help="输出目录，默认 <dir>")
    ap.add_argument("--host", default="127.0.0.1", help="写入导入文件的代理主机地址（本机为 127.0.0.1，局域网代理盒填其内网 IP）")
    ap.add_argument("--auth", help="可选：写入导入文件的 SOCKS5 认证凭据（格式 username:password）")
    ap.add_argument("--show-exit-ip", action="store_true", help="在 test-results.md 中显示真实出口 IP（仅本机查看，勿外传）")
    args = ap.parse_args()

    auth_prefix = ""
    if args.auth:
        if ":" not in args.auth:
            sys.exit("--auth 格式错误，需为 username:password")
        u, p = args.auth.split(":", 1)
        if not u or not p:
            sys.exit("--auth 用户名和密码均不能为空")
        auth_prefix = f"{quote(u, safe='')}:{quote(p, safe='')}@"

    raw = args.raw or os.path.join(args.dir, "test_raw.tsv")
    tier1 = args.tier1 or os.path.join(args.dir, "tier1.txt")
    port_map = args.port_map or os.path.join(args.dir, "port-map.tsv")
    out_dir = args.out_dir or args.dir
    if not os.path.exists(raw):
        sys.exit(f"找不到测试结果文件：{raw}")
    os.makedirs(out_dir, exist_ok=True)

    # port-map.tsv 作为回退，tier1.txt 优先级更高（带预期出口 IP）
    nodes = parse_port_map(port_map)
    nodes.update(parse_tier1(tier1))
    results = parse_raw(raw)

    import_lines = []
    rows = []
    ok_count = 0
    failed_ports = []
    for port in sorted(results):
        attempts = results[port]
        good = next((a for a in attempts if a["ok"]), None)
        region, node, expected = nodes.get(port, ("", "", ""))
        label = f"{region} {node}".strip() or f"PORT-{port}"
        if good:
            ok_count += 1
            eff_region = region or good["country"]
            if eff_region and node:
                if node.upper().startswith(f"{eff_region.upper()}-") or node.upper().startswith(f"{eff_region.upper()} "):
                    raw_remark = node
                else:
                    raw_remark = f"{eff_region}-{node}"
            else:
                raw_remark = node or f"{eff_region}-{port}".strip("-")
            remark = sanitize_remark(raw_remark) or f"PORT-{port}"
            import_lines.append(f"socks5://{auth_prefix}{args.host}:{port}{{{remark}}}")
            notes = []
            if expected and good["ip"] and expected != good["ip"]:
                notes.append("出口 IP 与清单记录不同")
            if region and good["country"] and region.upper() != good["country"].upper():
                notes.append(f"实测国家 {good['country']} 与清单地区 {region} 不一致")
            note = "；".join(notes)
            ip = good["ip"] if args.show_exit_ip else "<hidden>"
            location = f"{good['country']} / {good['city']}".strip(" /") or "-"
            rows.append((port, label, "可用", ip, location, fmt_time(good["time"]), note))
        else:
            failed_ports.append(port)
            retried = len(attempts) > 1
            status = "失败（重试仍失败）" if retried else "失败"
            last = attempts[-1]
            rows.append((port, label, status, "-", "-", fmt_time(last["time"]), last["result"]))

    import_path = os.path.join(out_dir, "adspower-import.txt")
    with open(import_path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(import_lines) + ("\n" if import_lines else ""))
    if auth_prefix:
        try:
            os.chmod(import_path, 0o600)
        except OSError:
            pass

    now = datetime.datetime.now().strftime("%Y-%m-%d %H:%M")
    md = [
        "# 本地多端口代理测试报告（AdsPower）",
        "",
        f"- 生成时间：{now}（本机时间）",
        "- 测试方式：`curl --socks5-hostname 127.0.0.1:PORT` -> `https://ipinfo.io/json`（回退 `http://ip-api.com/json`），失败自动重试 1 次。",
        f"- 出口 IP 策略：{'已隐藏（可安全归档）' if not args.show_exit_ip else '已明文显示（仅限本机排查，请勿外传）'}",
        "",
        "| 端口 | 节点 | 状态 | 出口 IP | 国家 / 城市 | 耗时 (s) | 备注 |",
        "|---|---|---|---|---|---|---|",
    ]
    for r in rows:
        md.append("| " + " | ".join(md_escape(x) for x in r) + " |")
    summary = f"可用：{ok_count} / {len(results)}。"
    if failed_ports:
        summary += f" 不可用端口：{', '.join(str(p) for p in failed_ports)}（已从 adspower-import.txt 自动剔除）。"
    md += ["", summary, ""]

    md_path = os.path.join(out_dir, "test-results.md")
    with open(md_path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(md))

    print(f"已写出 {import_path}（共 {len(import_lines)} 条可用代理）")
    print(f"已写出 {md_path}")
    if import_lines and not auth_prefix:
        print("\n".join(import_lines))
    elif import_lines and auth_prefix:
        print("（导入文件含认证凭据，权限已设为 600，终端不回显明文密码，请直接查看文件）")


if __name__ == "__main__":
    main()
