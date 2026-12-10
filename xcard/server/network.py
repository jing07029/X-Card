"""Best-effort IPv4 discovery and explicit LAN / mesh / virtual categories."""

import ipaddress
import locale
import os
import re
import socket
import subprocess
from urllib.parse import urlsplit

VIRTUAL_NAMES = ("meta", "clash", "mihomo", "sing-box", "vethernet", "hyper-v",
                 "vmware", "virtualbox", "docker", "wsl", "loopback", "tap-windows", "wintun")
MESH_NAMES = ("tailscale", "zerotier")
EXCLUDED = tuple(ipaddress.ip_network(value) for value in
                 ("127.0.0.0/8", "169.254.0.0/16", "198.18.0.0/15", "0.0.0.0/8"))
PRIVATE = tuple(ipaddress.ip_network(value) for value in
                ("192.168.0.0/16", "10.0.0.0/8", "172.16.0.0/12"))
MESH = ipaddress.ip_network("100.64.0.0/10")


def parse_ipconfig(output: str) -> dict[str, str]:
    """Retain adapter headings in both English and localized ipconfig output."""
    names, current = {}, ""
    for line in output.splitlines():
        if line and not line[0].isspace() and line.rstrip().endswith(":"):
            current = line.strip().rstrip(":")
        if "IPv4" in line:
            for candidate in re.findall(r"\b(?:\d{1,3}\.){3}\d{1,3}\b", line):
                names[candidate] = current
    return names


def discover_interfaces() -> list[tuple[str, str]]:
    addresses: set[str] = set()
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
            probe.connect(("192.0.2.1", 80))  # Routing lookup only; sends no packets.
            addresses.add(probe.getsockname()[0])
    except OSError:
        pass
    try:
        addresses.update(info[4][0] for info in socket.getaddrinfo(
            socket.gethostname(), None, socket.AF_INET, socket.SOCK_DGRAM))
    except OSError:
        pass
    names = {}
    if os.name == "nt":
        try:
            result = subprocess.run(["ipconfig"], capture_output=True, timeout=2,
                                    creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            encoding = locale.getpreferredencoding(False) or "utf-8"
            try:
                output = result.stdout.decode(encoding, errors="replace")
            except LookupError:
                output = result.stdout.decode("utf-8", errors="replace")
            names = parse_ipconfig(output)
            addresses.update(names)
        except (OSError, subprocess.SubprocessError):
            pass
    return [(ip, names.get(ip, "")) for ip in sorted(addresses)]


def classify_interfaces(interfaces) -> dict[str, list[str]]:
    """Pure classification of (IPv4, adapter name) pairs (or unnamed IPv4s)."""
    lan, mesh, filtered = set(), set(), set()
    for entry in interfaces:
        address, name = (entry, "") if isinstance(entry, str) else entry
        try:
            ip = ipaddress.IPv4Address(address)
        except ipaddress.AddressValueError:
            continue
        name = name.casefold()
        if any(ip in network for network in EXCLUDED):
            filtered.add(str(ip))
        elif ip in MESH or any(part in name for part in MESH_NAMES):
            mesh.add(str(ip))
        elif any(part in name for part in VIRTUAL_NAMES):
            filtered.add(str(ip))
        elif any(ip in network for network in PRIVATE):
            lan.add(str(ip))
    return {"lan_ips": sorted(lan), "vpn_mesh_ips": sorted(mesh),
            "virtual_nics_filtered": sorted(filtered)}


def normalize_public_url(value: str | None) -> str | None:
    if value is None or value == "":
        return None
    if (not isinstance(value, str) or "\\" in value or "@" in value
            or any(c.isspace() or ord(c) < 32 or ord(c) == 127 for c in value)):
        raise ValueError("Public URL must be an absolute HTTP(S) URL")
    parsed = urlsplit(value)
    if parsed.scheme not in ("http", "https") or not parsed.hostname or parsed.username or parsed.password:
        raise ValueError("Public URL must be an absolute HTTP(S) URL")
    # Validate a possibly supplied port as well.
    parsed.port
    hostname = parsed.hostname
    if ":" in hostname:
        if "%" in hostname or not re.fullmatch(r"\[[^\]]+\](?::[0-9]+)?", parsed.netloc):
            raise ValueError("Invalid public URL hostname")
        ipaddress.IPv6Address(hostname)
    else:
        try:
            hostname = hostname.encode("idna").decode("ascii")
        except UnicodeError as exc:
            raise ValueError("Invalid public URL hostname") from exc
        if len(hostname) > 253 or not all(
                re.fullmatch(r"[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?", label)
                for label in hostname.rstrip(".").split(".")):
            raise ValueError("Invalid public URL hostname")
    if parsed.netloc.endswith(":"):
        raise ValueError("Invalid public URL port")
    if parsed.query or parsed.fragment:
        raise ValueError("Public URL cannot contain a query or fragment")
    return value.rstrip("/")


def parse_trusted_proxies(value: str | None) -> set[str]:
    """An explicit boolean enables loopback; a CSV list trusts only those IPs."""
    value = (value or "").strip()
    if value.casefold() in ("", "0", "false", "no", "off"):
        return set()
    if value.casefold() in ("1", "true", "yes", "on"):
        return {"127.0.0.1", "::1"}
    return {str(ipaddress.ip_address(address.strip())) for address in value.split(",")}


def forwarded_origin(headers, *, remote: str | None = None,
                     trusted_proxies: set[str] | None = None) -> str | None:
    if remote is None or remote not in (trusted_proxies or set()):
        return None
    proto, host = headers.get("X-Forwarded-Proto"), headers.get("X-Forwarded-Host")
    if not proto or not host:
        return None
    proto, host = proto.split(",")[-1].strip(), host.split(",")[-1].strip()
    if proto not in ("http", "https") or any(c in host for c in "/\\?#@"):
        return None
    try:
        return normalize_public_url(f"{proto}://{host}")
    except ValueError:
        return None


def network_info(port: int, host: str = "0.0.0.0", *, interfaces=None,
                 public_url: str | None = None, tunnel: dict | None = None, headers=None,
                 remote: str | None = None, trusted_proxies: set[str] | None = None) -> dict:
    host = host.strip("[]")
    wildcard = host in ("0.0.0.0", "::", "")
    candidates = discover_interfaces() if interfaces is None and wildcard else (interfaces or [])
    groups = classify_interfaces(candidates)
    local, lan, mesh = [], [], []
    if wildcard:
        local = [f"http://localhost:{port}"]
        lan = [f"http://{ip}:{port}" for ip in groups["lan_ips"]]
        mesh = [f"http://{ip}:{port}" for ip in groups["vpn_mesh_ips"]]
    else:
        url = f"http://{'[' + host + ']' if ':' in host else host}:{port}"
        bound = classify_interfaces([(host, "")])
        if bound["lan_ips"]:
            lan = [url]
        elif bound["vpn_mesh_ips"]:
            mesh = [url]
        elif bound["virtual_nics_filtered"] and not host.startswith("127."):
            groups["virtual_nics_filtered"] = bound["virtual_nics_filtered"]
        else:
            local = [url]
    tunnel = tunnel or {"enabled": False, "provider": None, "status": "off", "public_url": None, "error": None}
    public = (normalize_public_url(public_url) or tunnel.get("public_url")
              or forwarded_origin(headers or {}, remote=remote, trusted_proxies=trusted_proxies))
    urls = list(dict.fromkeys(([public] if public else []) + local + lan + mesh))
    return {"host": host, "port": port, "urls": urls, "local_urls": local, "lan_urls": lan,
            "vpn_mesh_urls": mesh, "public_url": public, "tunnel": dict(tunnel),
            "virtual_nics_filtered": groups["virtual_nics_filtered"]}
