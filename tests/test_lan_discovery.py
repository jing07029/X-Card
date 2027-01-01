"""Exercise LAN discovery with real UDP sockets and aiohttp lifecycle hooks."""

import asyncio
from contextlib import asynccontextmanager
import json
import socket
import sys
import threading
from unittest.mock import Mock

from aiohttp.test_utils import TestClient, TestServer
import pytest

from xcard import __main__ as cli
from xcard.server import api, discovery, network
from xcard.server.app import DISCOVERY, create_app
from xcard.server.discovery import DISCOVER_MAGIC, SERVER_MAGIC, LanDiscoveryResponder

PLAIN_PROBE = b"XCARD_DISCOVER_V1"


@asynccontextmanager
async def running_responder(**kwargs):
    options = {"http_host": "127.0.0.1", "http_port": 8080, "rooms_getter": list,
               "discovery_port": 0}
    responder = LanDiscoveryResponder(**(options | kwargs))
    assert await responder.start()
    try:
        yield responder
    finally:
        await responder.stop()


@asynccontextmanager
async def udp_client(port):
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as client:
        client.setblocking(False)
        await asyncio.get_running_loop().sock_connect(client, ("127.0.0.1", port))
        yield client


async def receive(client, timeout=2):
    packet = await asyncio.wait_for(asyncio.get_running_loop().sock_recv(client, 4096), timeout)
    return json.loads(packet)


async def probe(client, packet):
    await asyncio.get_running_loop().sock_sendall(client, packet)
    return await receive(client)


def json_probe(nonce):
    return json.dumps({"magic": DISCOVER_MAGIC, "nonce": nonce}).encode("utf-8")


def test_json_discovery_reports_live_rooms(tmp_path, monkeypatch):
    monkeypatch.setattr(network, "discover_interfaces", lambda: [("192.168.1.20", "Wi-Fi")])

    async def scenario():
        app = create_app(db_path=tmp_path / "rooms.db", tunnel="off")
        async with TestServer(app):
            manager = app[api.ROOMS]
            async with running_responder(http_host="0.0.0.0", http_port=9876,
                                         rooms_getter=manager.list_rooms,
                                         server_name="纸牌服务器") as responder:
                async with udp_client(responder.port) as client:
                    request = json_probe("phone-探测-123")
                    reply = await probe(client, request)
                    assert reply == {
                        "magic": "XCARD_SERVER_V1",
                        "nonce": "phone-探测-123",
                        "server_name": "纸牌服务器",
                        "port": 9876,
                        "lan_urls": ["http://192.168.1.20:9876"],
                        "room_count": 0,
                        "rooms": [],
                    }
                    room = await manager.create_room("Host")
                    assert await probe(client, request) == (
                        reply | {"room_count": 1, "rooms": [room["room_code"]]}
                    )

    asyncio.run(scenario())


def test_plain_discovery_uses_empty_nonce_and_hostname():
    async def scenario():
        async with running_responder() as responder:
            async with udp_client(responder.port) as client:
                assert await probe(client, b" \t" + PLAIN_PROBE + b"\r\n") == {
                    "magic": SERVER_MAGIC,
                    "nonce": "",
                    "server_name": socket.gethostname(),
                    "port": 8080,
                    "lan_urls": [],
                    "room_count": 0,
                    "rooms": [],
                }

    asyncio.run(scenario())


def test_discovery_uses_cached_lan_urls(monkeypatch):
    async def scenario():
        loop_thread = threading.get_ident()
        urls = ["http://192.168.1.20:8080"]

        def get_network_info(port, host):
            assert threading.get_ident() != loop_thread
            return {"lan_urls": urls}

        network_info = Mock(side_effect=get_network_info)
        monkeypatch.setattr(discovery, "network_info", network_info)
        async with running_responder(http_host="0.0.0.0") as responder:
            async with udp_client(responder.port) as client:
                for packet in (PLAIN_PROBE, json_probe("cached")):
                    assert (await probe(client, packet))["lan_urls"] == urls
            network_info.assert_called_once_with(8080, "0.0.0.0")

    asyncio.run(scenario())


def test_discovery_refreshes_lan_urls_and_stops_refresh_task(monkeypatch):
    initial_urls = ["http://192.168.1.20:8080"]
    updated_urls = ["http://192.168.1.21:8080"]
    urls = initial_urls

    def get_network_info(port, host):
        return {"lan_urls": urls}

    monkeypatch.setattr(discovery, "network_info", get_network_info)
    monkeypatch.setattr(discovery, "LAN_URL_REFRESH_SECONDS", 0.01)

    async def scenario():
        nonlocal urls
        async with running_responder(http_host="0.0.0.0") as responder:
            refresh_task = responder._refresh_task
            async with udp_client(responder.port) as client:
                assert (await probe(client, PLAIN_PROBE))["lan_urls"] == initial_urls
                urls = updated_urls
                async with asyncio.timeout(2):
                    while (await probe(client, PLAIN_PROBE))["lan_urls"] != updated_urls:
                        await asyncio.sleep(0.01)
        assert refresh_task.cancelled()

    asyncio.run(scenario())


@pytest.mark.parametrize("http_host", ["localhost", " LOCALHOST ", "::1", "127.0.0.1"])
def test_discovery_binds_loopback_for_loopback_http_hosts(http_host):
    async def scenario():
        async with running_responder(http_host=http_host) as responder:
            transport, _ = responder._endpoint
            assert transport.get_extra_info("sockname") == ("127.0.0.1", responder.port)

    asyncio.run(scenario())


@pytest.mark.parametrize(("http_host", "allowed_sources"), [
    ("0.0.0.0", {"10.1.2.3", "172.16.1.2", "192.168.1.50", "127.0.0.1"}),
    ("localhost", {"127.0.0.1"}),
])
def test_discovery_filters_probe_sources(http_host, allowed_sources):
    async def scenario():
        responder = LanDiscoveryResponder(http_host=http_host, http_port=8080, rooms_getter=list)
        protocol = discovery._DiscoveryProtocol(responder)
        transport = Mock()
        protocol.connection_made(transport)
        for source in (
            "8.8.8.8", "198.18.0.1", "169.254.1.2", "172.32.1.2", "fc00::1", "invalid",
            "10.1.2.3", "172.16.1.2", "192.168.1.50", "127.0.0.1",
        ):
            transport.sendto.reset_mock()
            addr = (source, 54321)
            protocol.datagram_received(PLAIN_PROBE, addr)
            if source in allowed_sources:
                transport.sendto.assert_called_once()
                payload, destination = transport.sendto.call_args.args
                assert destination == addr
                assert json.loads(payload)["magic"] == SERVER_MAGIC
            else:
                transport.sendto.assert_not_called()

    asyncio.run(scenario())


def test_discovery_ignores_invalid_packets_and_keeps_responding():
    async def scenario():
        loop = asyncio.get_running_loop()
        async with running_responder() as responder:
            async with udp_client(responder.port) as client:
                for invalid in (
                    b"\xff", b"{", b"[]", b'"XCARD_DISCOVER_V1"',
                    b'{"magic":"OTHER"}', b"OTHER", PLAIN_PROBE.ljust(1025),
                    json_probe("\ud800"),
                ):
                    await loop.sock_sendall(client, invalid)
                with pytest.raises(TimeoutError):
                    await receive(client, timeout=0.15)
                assert responder.running
                reply = await probe(client, json_probe("still-here"))
                assert reply["magic"] == SERVER_MAGIC
                assert reply["nonce"] == "still-here"

    asyncio.run(scenario())


def test_discovery_sanitizes_nonce_and_limits_room_codes():
    async def scenario():
        rooms = [None, {}, {"room_code": ""}] + [{"room_code": i} for i in range(1, 35)]
        async with running_responder(rooms_getter=lambda: rooms) as responder:
            async with udp_client(responder.port) as client:
                for request, expected_nonce in (
                    (json_probe("房" * 65), "房" * 64),
                    (json_probe(123), ""),
                    (b'{"magic":"XCARD_DISCOVER_V1"}', ""),
                ):
                    reply = await probe(client, request)
                    assert reply["nonce"] == expected_nonce
                    assert reply["room_count"] == len(rooms)
                    assert reply["rooms"] == [str(i) for i in range(1, 30)]

    asyncio.run(scenario())


def test_app_discovery_lifecycle(tmp_path):
    async def scenario():
        app = create_app(db_path=tmp_path / "discovery.db", host="127.0.0.1",
                         tunnel="off", enable_discovery=True, discovery_port=0)
        responder = app[DISCOVERY]
        assert not responder.running
        assert responder.port is None
        async with TestServer(app):
            port = responder.port
            assert responder.running
            assert port > 0
            async with udp_client(port) as client:
                assert (await probe(client, PLAIN_PROBE))["magic"] == SERVER_MAGIC
        assert not responder.running
        assert responder.port is None
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as replacement:
            replacement.bind(("127.0.0.1", port))

    asyncio.run(scenario())


def test_port_in_use_leaves_http_running(tmp_path, caplog):
    async def scenario():
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as occupied:
            if sys.platform == "win32":
                occupied.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
            occupied.bind(("127.0.0.1", 0))
            app = create_app(db_path=tmp_path / "occupied.db", host="127.0.0.1", tunnel="off",
                             enable_discovery=True, discovery_port=occupied.getsockname()[1])
            responder = app[DISCOVERY]
            assert await responder.start() is False
            async with TestClient(TestServer(app)) as client:
                assert not responder.running
                assert responder.port is None
                async with client.get("/api/v1/rooms") as response:
                    assert response.status == 200

    asyncio.run(scenario())
    assert "LAN discovery could not bind UDP" in caplog.text


@pytest.mark.parametrize("disable", [False, True])
def test_cli_discovery_defaults_on(monkeypatch, capsys, disable):
    args = ["run.py", "--port", "8080", "--tunnel", "off"]
    if disable:
        args.append("--no-discovery")
    monkeypatch.setattr(sys, "argv", args)
    monkeypatch.setattr(network, "discover_interfaces", list)
    monkeypatch.setattr(cli.web, "run_app", lambda app, **kwargs: None)
    options = {}
    monkeypatch.setattr(cli, "create_app", lambda **kwargs: options.update(kwargs))

    cli.main()

    assert options["enable_discovery"] is not disable
    assert ("LAN Discovery: UDP 41975" in capsys.readouterr().out) is not disable
