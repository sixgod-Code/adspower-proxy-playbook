#!/usr/bin/env python3
"""
camoufox_launch.example.py — Camoufox 持久化单环境启动模板（对接本地或局域网 mihomo SOCKS5 端口）。

实测避坑要点：
  1. 显式传入标准 --locale（如 zh-TW / ja-JP / en-US / de-DE），避免 geoip=True 随机挑选冷门方言码
     （例如 da-DE / aoz-ID / nso-ZA / yue-HK）导致目标站判定「语言不一致」；
  2. 使用独立的持久化 --profile-dir（user_data_dir），避免每次重启丢失 Cookie 或设备画像剧变；
  3. 代理密码通过命令行或环境变量传入，严禁硬编码到脚本中。

前置依赖：
  pip install camoufox[geoip]
  python3 -m camoufox fetch

用法示例：
  # 本机 mihomo 端口（免认证）
  python3 camoufox_launch.example.py --profile-dir ./profiles/tw-01 --proxy socks5://127.0.0.1:20002 --locale zh-TW

  # 独立局域网代理盒（带认证，示例使用 RFC 5737 占位 IP）
  PROXY_USER=demo PROXY_PASS=REPLACE_WITH_STRONG_PASS \
    python3 camoufox_launch.example.py --profile-dir ./profiles/jp-01 --proxy socks5://192.0.2.50:20009 --locale ja-JP
"""
import argparse
import os
import sys


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--profile-dir", required=True, help="独立持久化用户数据目录（每个账号一个目录）")
    ap.add_argument("--proxy", required=True, help="SOCKS5 代理地址，例如 socks5://127.0.0.1:20002")
    ap.add_argument("--locale", default="zh-TW", help="显式指定标准语言码（推荐：zh-TW / ja-JP / en-US / en-GB / de-DE）")
    ap.add_argument("--os", dest="target_os", choices=("windows", "macos", "linux"), default="windows", help="声明的操作系统画像")
    ap.add_argument("--url", default="https://ipinfo.io/json", help="启动后默认打开的验收页面")
    ap.add_argument("--virtual-display", action="store_true", help="无头 Linux 环境下启用 Xvfb 虚拟显示（headless='virtual'）")
    args = ap.parse_args()

    try:
        from camoufox.sync_api import Camoufox
    except ImportError:
        sys.exit("请先安装 Camoufox：pip install 'camoufox[geoip]' && python3 -m camoufox fetch")

    proxy_cfg = {"server": args.proxy}
    proxy_user = os.environ.get("PROXY_USER")
    proxy_pass = os.environ.get("PROXY_PASS")
    if proxy_user and proxy_pass:
        proxy_cfg["username"] = proxy_user
        proxy_cfg["password"] = proxy_pass

    os.makedirs(args.profile_dir, exist_ok=True)
    headless_mode = "virtual" if args.virtual_display else False

    with Camoufox(
        persistent_context=True,
        user_data_dir=os.path.abspath(args.profile_dir),
        proxy=proxy_cfg,
        geoip=True,
        locale=args.locale,
        os=args.target_os,
        headless=headless_mode,
    ) as context:
        page = context.pages[0] if context.pages else context.new_page()
        page.goto(args.url, wait_until="domcontentloaded", timeout=30000)
        print(f"Camoufox 已启动（profile={args.profile_dir}，locale={args.locale}），关闭浏览器窗口或按回车退出。")
        try:
            input()
        except EOFError:
            pass


if __name__ == "__main__":
    main()
