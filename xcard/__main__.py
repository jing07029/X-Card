"""Launch the local X-Card server: python -m xcard."""

import argparse
import os

from aiohttp import web

from xcard.config import SERVER_HOST, SERVER_PORT
from xcard.server.api import server_urls
from xcard.server.app import SafeAccessLogger, create_app


def main() -> None:
    parser = argparse.ArgumentParser(description="X-Card multiplayer server / 多人纸牌服务器")
    parser.add_argument("--host", default=os.environ.get("XCARD_HOST", SERVER_HOST))
    parser.add_argument("--port", type=int, default=os.environ.get("XCARD_PORT", SERVER_PORT))
    args = parser.parse_args()
    if not 1 <= args.port <= 65535:
        parser.error("port must be between 1 and 65535")
    print("X-Card 服务器已启动 / Server URLs:", flush=True)
    for url in server_urls(args.port, args.host):
        print(f"  {url}", flush=True)
    print("同一局域网的玩家可通过以上地址加入 / Share a LAN URL with other players", flush=True)
    web.run_app(create_app(host=args.host, port=args.port), host=args.host, port=args.port,
                access_log_class=SafeAccessLogger)


if __name__ == "__main__":
    main()
