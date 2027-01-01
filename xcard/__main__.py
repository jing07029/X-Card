"""Launch the local X-Card server: python -m xcard."""

import argparse
import os

from aiohttp import web

from xcard.config import SERVER_HOST, SERVER_PORT
from xcard.server.app import SafeAccessLogger, create_app
from xcard.server.discovery import DISCOVERY_PORT
from xcard.server.network import network_info, parse_trusted_proxies


def main() -> None:
    parser = argparse.ArgumentParser(description="X-Card multiplayer server / 多人纸牌服务器")
    parser.add_argument("--host", default=os.environ.get("XCARD_HOST", SERVER_HOST))
    parser.add_argument("--port", type=int, default=os.environ.get("XCARD_PORT", SERVER_PORT))
    parser.add_argument("--public-url", default=os.environ.get("XCARD_PUBLIC_URL"))
    parser.add_argument("--trust-proxy", nargs="?", const="true",
                        default=os.environ.get("XCARD_TRUST_PROXY"),
                        help="Trust loopback proxies, or a comma-separated list of proxy IPs")
    parser.add_argument("--tunnel", choices=("off", "auto", "cloudflared", "localhost.run"),
                        default=os.environ.get("XCARD_TUNNEL", "off"))
    parser.add_argument("--no-discovery", action="store_true", help="Disable LAN UDP auto-discovery")
    args = parser.parse_args()
    if not 1 <= args.port <= 65535:
        parser.error("port must be between 1 and 65535")
    if args.tunnel not in ("off", "auto", "cloudflared", "localhost.run"):
        parser.error("invalid XCARD_TUNNEL mode")
    try:
        trusted_proxies = parse_trusted_proxies(args.trust_proxy)
        info = network_info(args.port, args.host, public_url=args.public_url)
    except ValueError as exc:
        parser.error(str(exc))
    print("X-Card 服务器 / Server URLs:", flush=True)
    for label, key in (("本机 / Local", "local_urls"), ("局域网 / LAN", "lan_urls"),
                       ("组网 / VPN Mesh", "vpn_mesh_urls")):
        if info[key]:
            print(f"  {label}:", flush=True)
            for url in info[key]:
                print(f"    {url}", flush=True)
    if info["public_url"]:
        print(f"  公网 / Public: {info['public_url']}", flush=True)
    if not args.no_discovery:
        print(f"  局域网自动发现 / LAN Discovery: UDP {DISCOVERY_PORT} (手机 App 打开自动连接，无需输入 IP)", flush=True)
    print(f"  Tunnel: {'off' if args.tunnel == 'off' else args.tunnel + ' (starting; URL will appear when ready)'}", flush=True)
    print("同一局域网的玩家可通过以上地址加入 / Share a LAN URL with other players", flush=True)
    web.run_app(create_app(host=args.host, port=args.port, public_url=args.public_url,
                          tunnel=args.tunnel, trusted_proxies=trusted_proxies,
                          enable_discovery=not args.no_discovery), host=args.host, port=args.port,
                access_log_class=SafeAccessLogger)


if __name__ == "__main__":
    main()
