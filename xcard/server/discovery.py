"""Respond to X-Card discovery probes over IPv4 UDP."""

import asyncio
from collections.abc import Callable
import ipaddress
import json
import logging
import socket

from xcard.server.network import PRIVATE, network_info

DISCOVERY_PORT = 41975
DISCOVER_MAGIC = "XCARD_DISCOVER_V1"
SERVER_MAGIC = "XCARD_SERVER_V1"
LAN_URL_REFRESH_SECONDS = 15

logger = logging.getLogger(__name__)


class _DiscoveryProtocol(asyncio.DatagramProtocol):
    def __init__(self, responder: "LanDiscoveryResponder"):
        self.responder = responder
        self.closed = asyncio.get_running_loop().create_future()

    def connection_made(self, transport):
        self.transport = transport

    def connection_lost(self, exc):
        if not self.closed.done():
            self.closed.set_result(None)

    def datagram_received(self, data, addr):
        if len(data) > 1024:
            return
        responder = self.responder
        try:
            sender = ipaddress.ip_address(addr[0])
            if not sender.is_loopback and (
                responder._loopback_only or not any(sender in subnet for subnet in PRIVATE)
            ):
                return
            message = data.decode("utf-8").strip()
            nonce = ""
            if message != DISCOVER_MAGIC:
                probe = json.loads(message)
                if not isinstance(probe, dict) or probe.get("magic") != DISCOVER_MAGIC:
                    return
                value = probe.get("nonce")
                if isinstance(value, str):
                    nonce = value[:64]
        except (ValueError, RecursionError):
            return

        rooms = responder.rooms_getter() or []
        room_codes = [str(r["room_code"]) for r in rooms[:32]
                      if isinstance(r, dict) and r.get("room_code")]
        payload = {
            "magic": SERVER_MAGIC,
            "nonce": nonce,
            "server_name": responder.server_name,
            "port": responder.http_port,
            "lan_urls": responder._lan_urls,
            "room_count": len(rooms),
            "rooms": room_codes,
        }
        try:
            self.transport.sendto(json.dumps(payload, ensure_ascii=False).encode("utf-8"), addr)
        except (OSError, UnicodeEncodeError):
            return


class LanDiscoveryResponder:
    def __init__(self, *, http_host: str, http_port: int,
                 rooms_getter: Callable[[], list[dict]],
                 discovery_port: int = DISCOVERY_PORT, server_name: str | None = None):
        self.http_host = http_host
        self.http_port = http_port
        self.rooms_getter = rooms_getter
        self.discovery_port = discovery_port
        self.server_name = socket.gethostname() if server_name is None else server_name
        self._loopback_only = http_host.strip().lower() in ("127.0.0.1", "localhost", "::1")
        self._lan_urls: list[str] = []
        self._refresh_task: asyncio.Task | None = None
        self._lifecycle_lock = asyncio.Lock()
        self._endpoint: tuple[asyncio.DatagramTransport, _DiscoveryProtocol] | None = None

    @property
    def port(self) -> int | None:
        if self._endpoint is None:
            return None
        transport, _ = self._endpoint
        return transport.get_extra_info("sockname")[1]

    @property
    def running(self) -> bool:
        return self._endpoint is not None

    async def _update_lan_urls(self) -> None:
        info = await asyncio.to_thread(network_info, self.http_port, self.http_host)
        self._lan_urls = info.get("lan_urls", [])

    async def _refresh_lan_urls(self) -> None:
        while True:
            await asyncio.sleep(LAN_URL_REFRESH_SECONDS)
            await self._update_lan_urls()

    async def start(self) -> bool:
        async with self._lifecycle_lock:
            if self.running:
                return True
            bind_host = "127.0.0.1" if self._loopback_only else "0.0.0.0"
            await self._update_lan_urls()
            sock = None
            try:
                # Modern asyncio omits reuse_address for UDP. Set socket options before binding.
                sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                try:
                    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
                except (OSError, TypeError):
                    pass
                sock.bind((bind_host, self.discovery_port))
                sock.setblocking(False)
                self._endpoint = await asyncio.get_running_loop().create_datagram_endpoint(
                    lambda: _DiscoveryProtocol(self), sock=sock,
                )
                sock = None  # The transport owns the socket now.
            except OSError as exc:
                logger.warning("LAN discovery could not bind UDP %s:%d: %s",
                               bind_host, self.discovery_port, exc)
                return False
            finally:
                if sock is not None:
                    sock.close()
            self._refresh_task = asyncio.create_task(self._refresh_lan_urls())
            return True

    async def stop(self) -> None:
        async with self._lifecycle_lock:
            if self._endpoint is not None:
                transport, protocol = self._endpoint
                self._endpoint = None
                transport.close()
                refresh_task = self._refresh_task
                self._refresh_task = None
                if refresh_task is not None:
                    refresh_task.cancel()
                    await asyncio.gather(refresh_task, return_exceptions=True)
                await protocol.closed
