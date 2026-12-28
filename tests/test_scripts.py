import os
import subprocess
import sys
import tempfile
import unittest

import yaml

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
SCRIPTS_DIR = os.path.join(REPO_ROOT, "scripts")
sys.path.insert(0, SCRIPTS_DIR)

import make_import  # noqa: E402
import make_multiport  # noqa: E402


class TestMakeMultiport(unittest.TestCase):
    def test_parse_plain_and_markdown_tier1(self):
        with tempfile.TemporaryDirectory() as td:
            p = os.path.join(td, "tier1.txt")
            with open(p, "w", encoding="utf-8") as f:
                f.write(
                    "| 节点 | 地区 | 协议 | 出口IP | ISP | 本地代理 |\n"
                    "|---|---|---|---|---|---|\n"
                    "| HK-HOME-01 | HK | anytls | 192.0.2.1 | ISP-A | 127.0.0.1:20001 |\n"
                    "| TW-DUP | TW | ss | 192.0.2.2 | ISP-B | 未单独分配，同出口IP见 127.0.0.1:20002 |\n"
                    "TW-ISP-01 | TW | ss | 192.0.2.2 | ISP-B | 127.0.0.1:20002\n"
                )
            rows = make_multiport.parse_tier1_txt(p)
            self.assertEqual(
                rows,
                [
                    (20001, "HK", "HK-HOME-01"),
                    (20002, "TW", "TW-ISP-01"),
                ],
            )

    def test_cli_generates_fail_closed_config_and_map(self):
        with tempfile.TemporaryDirectory() as td:
            src = os.path.join(td, "tier1.yaml")
            out = os.path.join(td, "mihomo_multiport.yaml")
            map_out = os.path.join(td, "port-map.tsv")
            data = {
                "hosts": {"node-a.example.invalid": "192.0.2.10"},
                "proxies": [
                    {"name": "剩余流量：100GB", "type": "ss", "server": "info.example.invalid", "port": 443},
                    {"name": "香港家宽-01", "type": "anytls", "server": "s1.example.invalid", "port": 443},
                    {"name": "香港家宽-01-dup", "type": "anytls", "server": "s1.example.invalid", "port": 443},
                    {"name": "日本东京-01", "type": "vless", "server": "s2.example.invalid", "port": 443},
                ],
            }
            with open(src, "w", encoding="utf-8") as f:
                yaml.safe_dump(data, f, allow_unicode=True)

            proc = subprocess.run(
                [
                    sys.executable,
                    os.path.join(SCRIPTS_DIR, "make_multiport.py"),
                    "--src",
                    src,
                    "--out",
                    out,
                    "--start-port",
                    "21001",
                    "--dedup-server",
                    "--exclude-regex",
                    "剩余流量",
                    "--force-ipv4",
                    "--map-out",
                    map_out,
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertIn("21001\tHK\t香港家宽-01", proc.stdout)
            self.assertIn("21002\tJP\t日本东京-01", proc.stdout)

            cfg = yaml.safe_load(open(out, encoding="utf-8"))
            self.assertFalse(cfg["allow-lan"])
            self.assertEqual(cfg["rules"], ["MATCH,REJECT"])
            self.assertEqual(len(cfg["listeners"]), 2)
            for proxy in cfg["proxies"]:
                self.assertEqual(proxy.get("ip-version"), "ipv4")
            for item in cfg["listeners"]:
                self.assertEqual(item["listen"], "127.0.0.1")
                self.assertEqual(item["type"], "mixed")

            with open(map_out, encoding="utf-8") as f:
                lines = f.read().splitlines()
            self.assertEqual(lines[0], "port\tregion\tnode")
            self.assertEqual(len(lines), 3)

    def test_duplicate_proxy_names_rejected(self):
        with self.assertRaises(SystemExit):
            make_multiport.build_mapping(
                [
                    {"name": "DUP", "server": "a.example.invalid", "port": 443},
                    {"name": "DUP", "server": "b.example.invalid", "port": 443},
                ]
            )

    def test_lan_listen_requires_auth_and_rejects_wildcard(self):
        with self.assertRaises(SystemExit):
            make_multiport.validate_listen("0.0.0.0", {"username": "u", "password": "p"})
        with self.assertRaises(SystemExit):
            make_multiport.validate_listen("192.0.2.50", None)
        self.assertEqual(
            make_multiport.validate_listen("192.0.2.50", {"username": "u", "password": "p"}),
            "192.0.2.50",
        )

    def test_cli_lan_proxy_box_mode_with_auth_and_log_level(self):
        with tempfile.TemporaryDirectory() as td:
            src = os.path.join(td, "tier1.yaml")
            out = os.path.join(td, "mihomo_multiport.yaml")
            data = {
                "proxies": [
                    {"name": "TW-ISP-01", "type": "ss", "server": "s1.example.invalid", "port": 443},
                ]
            }
            with open(src, "w", encoding="utf-8") as f:
                yaml.safe_dump(data, f, allow_unicode=True)

            proc = subprocess.run(
                [
                    sys.executable,
                    os.path.join(SCRIPTS_DIR, "make_multiport.py"),
                    "--src",
                    src,
                    "--out",
                    out,
                    "--listen",
                    "192.0.2.50",
                    "--auth",
                    "boxuser:boxpass",
                    "--log-level",
                    "warning",
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertNotIn("boxpass", proc.stdout)
            cfg = yaml.safe_load(open(out, encoding="utf-8"))
            self.assertEqual(cfg["log-level"], "warning")
            self.assertEqual(cfg["listeners"][0]["listen"], "192.0.2.50")
            self.assertEqual(
                cfg["listeners"][0]["users"],
                [{"username": "boxuser", "password": "boxpass"}],
            )


class TestMakeImport(unittest.TestCase):
    def test_clean_and_sanitize_remark(self):
        self.assertEqual(make_import.clean_name("🇭🇰 香港-01 [0.5x]"), "香港-01")
        self.assertEqual(make_import.sanitize_remark("HK-{高速}\t线路"), "HK-(高速) 线路")

    def test_cli_generates_sanitized_import_and_hidden_ip_report(self):
        with tempfile.TemporaryDirectory() as td:
            raw = os.path.join(td, "test_raw.tsv")
            port_map = os.path.join(td, "port-map.tsv")
            with open(port_map, "w", encoding="utf-8") as f:
                f.write(
                    "port\tregion\tnode\n"
                    "20001\tHK\t🇭🇰 HK-HOME-{01} [0.5]\n"
                    "20002\tTW\t台湾-ISP-01\n"
                    "20003\tJP\t日本-ISP-01\n"
                )
            with open(raw, "w", encoding="utf-8") as f:
                f.write(
                    "20001\t1\tok\t1.123\t192.0.2.11|HK|Hong Kong|ISP-HK\n"
                    "20002\t1\tfail(rc=52)\t3.10\t\n"
                    "20002\t2\tok\t1.500\t192.0.2.22|JP|Tokyo|ISP-JP\n"
                    "20003\t1\tfail(rc=52)\t3.40\t\n"
                    "20003\t2\tfail(rc=35)\t3.50\t\n"
                )

            subprocess.run(
                [
                    sys.executable,
                    os.path.join(SCRIPTS_DIR, "make_import.py"),
                    "--dir",
                    td,
                ],
                capture_output=True,
                text=True,
                check=True,
            )

            with open(os.path.join(td, "adspower-import.txt"), encoding="utf-8") as f:
                imp = f.read().splitlines()
            self.assertEqual(
                imp,
                [
                    "socks5://127.0.0.1:20001{HK-HOME-(01)}",
                    "socks5://127.0.0.1:20002{TW-台湾-ISP-01}",
                ],
            )

            with open(os.path.join(td, "test-results.md"), encoding="utf-8") as f:
                report = f.read()
            self.assertIn("<hidden>", report)
            self.assertNotIn("192.0.2.11", report)
            self.assertIn("实测国家 JP 与清单地区 TW 不一致", report)
            self.assertIn("可用：2 / 3。", report)
            self.assertIn("20003", report)

    def test_cli_lan_host_and_auth_import_url_encoding(self):
        with tempfile.TemporaryDirectory() as td:
            raw = os.path.join(td, "test_raw.tsv")
            port_map = os.path.join(td, "port-map.tsv")
            with open(port_map, "w", encoding="utf-8") as f:
                f.write("port\tregion\tnode\n20002\tTW\tTW-ISP-01\n")
            with open(raw, "w", encoding="utf-8") as f:
                f.write("20002\t1\tok\t1.10\t192.0.2.22|TW|Taipei|ISP-TW\n")

            proc = subprocess.run(
                [
                    sys.executable,
                    os.path.join(SCRIPTS_DIR, "make_import.py"),
                    "--dir",
                    td,
                    "--host",
                    "192.0.2.50",
                    "--auth",
                    "demo:p@ss#1",
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            # 含认证时不向 stdout 回显明文密码
            self.assertNotIn("p@ss#1", proc.stdout)
            with open(os.path.join(td, "adspower-import.txt"), encoding="utf-8") as f:
                imp = f.read().splitlines()
            self.assertEqual(imp, ["socks5://demo:p%40ss%231@192.0.2.50:20002{TW-ISP-01}"])


class TestSecretScanner(unittest.TestCase):
    def test_repo_passes_secret_audit(self):
        proc = subprocess.run(
            ["bash", os.path.join(SCRIPTS_DIR, "scan_secrets.sh"), REPO_ROOT],
            capture_output=True,
            text=True,
        )
        self.assertEqual(proc.returncode, 0, msg=proc.stdout + proc.stderr)
        self.assertIn("SECRET_AUDIT=0", proc.stdout)

    def test_scanner_catches_second_ip_on_same_line_and_proxy_uri(self):
        with tempfile.TemporaryDirectory() as td:
            bad_doc = os.path.join(td, "leak.md")
            leaked_ip = ".".join(["8", "8", "8", "8"])
            leaked_uri = "vless" + "://" + "acct123" + "@" + "node.internal.corp:443#n"
            with open(bad_doc, "w", encoding="utf-8") as f:
                f.write(f"local 127.0.0.1 and leaked {leaked_ip} on same line\n")
                f.write(f"node: {leaked_uri}\n")
            proc = subprocess.run(
                ["bash", os.path.join(SCRIPTS_DIR, "scan_secrets.sh"), td],
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn(leaked_ip, proc.stdout)
            self.assertIn("代理节点明文链接", proc.stdout)


if __name__ == "__main__":
    unittest.main()
