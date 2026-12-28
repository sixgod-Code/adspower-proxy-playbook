#!/usr/bin/env bash
# scan_secrets.sh — 扫描仓库目录，防止意外提交密钥、节点凭据、订阅链接、真实邮箱或公网 IP。
# 用法：bash scripts/scan_secrets.sh [目录]   默认扫描脚本所在项目根目录
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${1:-$(dirname "$HERE")}"

if ! command -v python3 >/dev/null 2>&1; then
  echo "错误：scan_secrets.sh 需要 python3" >&2
  exit 2
fi

python3 - "$ROOT" <<'PY'
import os
import re
import sys

root = os.path.abspath(sys.argv[1])
findings = []

FORBIDDEN_EXTS = (".zip", ".deb", ".pdf", ".pem", ".key", ".crx", ".7z", ".bak")
FORBIDDEN_NAMES = {
    "mihomo",
    "SunBrowser",
    "tier1.txt",
    "tier1.yaml",
    "mihomo_multiport.yaml",
    "adspower-import.txt",
    "test-results.md",
    "test_raw.tsv",
    "port-map.tsv",
    ".env",
}
ALLOWED_YAML_DIRS = ("templates/", ".github/")

EMAIL_RE = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
IPV4_RE = re.compile(r"\b(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})\b")
UUID_RE = re.compile(r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b")
PROXY_URI_RE = re.compile(r"\b(?:ss|vless|vmess|trojan|anytls|hysteria2|hy2|tuic)://[^\s\"'<>]+", re.IGNORECASE)
PRIVKEY_RE = re.compile(r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----")
TOKEN_RE = re.compile(r"\b(?:gh[pousr]_[A-Za-z0-9]{36,}|sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16})\b")
SUB_URL_RE = re.compile(r"https?://[^\s\"']*(?:subscribe|subscription|/sub[?/]|token=)", re.IGNORECASE)
CRED_ASSIGN_RE = re.compile(
    r"(?i)(?:password|passwd|uuid|token|api[_-]?key|secret|cookie|pbk)\s*[:=]\s*([^\s,#;\"']+|\"[^\"]+\"|'[^']+')"
)

PLACEHOLDER_HINTS = (
    "PLACEHOLDER",
    "EXAMPLE",
    "REPLACE_WITH_",
    "YOUR_",
    "<",
    "...",
    "$",
    "example",
    "dummy",
    "test",
    "redacted",
    "hidden",
    "你的",
)

ALLOWED_IPS = {"0.0.0.0", "2.9.2.0"}
ALLOWED_IP_PREFIXES = ("127.", "192.0.2.", "198.51.100.", "203.0.113.")


def is_placeholder(val: str) -> bool:
    cleaned = val.strip().strip("\"'`,")
    if not cleaned:
        return True
    return any(h in cleaned for h in PLACEHOLDER_HINTS)


print(f"扫描目录：{root}")

for dirpath, dirnames, filenames in os.walk(root):
    dirnames[:] = [d for d in dirnames if d not in (".git", "__pycache__", ".pytest_cache")]
    for fname in sorted(filenames):
        fpath = os.path.join(dirpath, fname)
        rel = os.path.relpath(fpath, root).replace(os.sep, "/")

        # 1. 禁止提交的文件类型或运行产物
        if fname in FORBIDDEN_NAMES or fname.endswith(FORBIDDEN_EXTS) or fname.startswith(".env."):
            findings.append(f"不应提交的文件：{rel}")
            continue
        if (fname.endswith(".yaml") or fname.endswith(".yml")) and not rel.startswith(ALLOWED_YAML_DIRS):
            findings.append(f"非模板/CI 的 YAML 配置：{rel}")
            continue

        # 跳过测试夹具中故意构造的扫描用例文件（仅限 tests/ 目录显式标注的文件）
        is_scanner_self = rel == "scripts/scan_secrets.sh"
        is_test_file = rel.startswith("tests/")

        try:
            with open(fpath, encoding="utf-8") as f:
                lines = f.read().splitlines()
        except (UnicodeDecodeError, OSError):
            continue

        for lineno, line in enumerate(lines, 1):
            loc = f"{rel}:{lineno}"

            # 2. 邮箱地址（允许 @example.invalid / @example.com 等 RFC 2606 占位域名）
            for m in EMAIL_RE.finditer(line):
                email = m.group(0)
                domain = email.split("@", 1)[1].lower()
                if domain in ("example.com", "example.org", "example.net", "example.invalid"):
                    continue
                if is_scanner_self:
                    continue
                findings.append(f"真实邮箱地址：{loc} -> {email}")

            # 3. 公网 IPv4（逐个 token 校验，避免同行多 IP 漏报）
            for m in IPV4_RE.finditer(line):
                ip = m.group(1)
                octets = [int(x) for x in ip.split(".")]
                if any(o > 255 for o in octets):
                    continue
                if ip in ALLOWED_IPS or ip.startswith(ALLOWED_IP_PREFIXES):
                    continue
                findings.append(f"疑似公网 IP：{loc} -> {ip}")

            # 4. UUID
            if not is_test_file:
                for m in UUID_RE.finditer(line):
                    findings.append(f"疑似 UUID：{loc} -> {m.group(0)}")

            # 5. 代理协议明文链接
            if not is_scanner_self:
                for m in PROXY_URI_RE.finditer(line):
                    uri = m.group(0)
                    if not is_placeholder(uri):
                        findings.append(f"疑似代理节点明文链接：{loc}")

            # 6. 私钥头
            if not is_scanner_self and PRIVKEY_RE.search(line):
                findings.append(f"疑似私钥内容：{loc}")

            # 7. 常见 API/GitHub Token
            if not is_scanner_self and TOKEN_RE.search(line):
                findings.append(f"疑似明文 Token/Key：{loc}")

            # 8. 订阅链接
            if not is_scanner_self and SUB_URL_RE.search(line):
                findings.append(f"疑似订阅链接：{loc}")

            # 9. 凭据字段非占位符赋值
            if not is_scanner_self and not is_test_file:
                for m in CRED_ASSIGN_RE.finditer(line):
                    val = m.group(1)
                    if not is_placeholder(val):
                        findings.append(f"疑似明文凭据赋值：{loc}")

if findings:
    for item in findings:
        print(f"[发现] {item}")
    print(f"共发现 {len(findings)} 处敏感风险，请先脱敏处理！")
    sys.exit(1)

print("未发现敏感泄露。")
print("SECRET_AUDIT=0")
PY
