"""Owned async subprocesses for optional public tunnels; no network on import."""

import asyncio
import logging
import re
import shutil

logger = logging.getLogger(__name__)
MODES = ("off", "auto", "cloudflared", "localhost.run")
PATTERNS = {
    "cloudflared": re.compile(r"https://[a-z0-9-]+\.trycloudflare\.com(?=$|[^a-z0-9.:-])", re.I),
    "localhost.run": re.compile(r"https://[a-z0-9.-]+\.(?:lhr\.life|localhost\.run)(?=$|[^a-z0-9.:-])", re.I),
}


def parse_tunnel_url(provider: str, line: str) -> str | None:
    pattern = PATTERNS.get(provider)
    match = pattern.search(line) if pattern else None
    return match.group(0) if match else None


class TunnelManager:
    STOP_TIMEOUT = 2.0
    OUTPUT_BUFFER_SIZE = 4096

    def __init__(self, port: int, mode: str = "off", host: str = "0.0.0.0"):
        if mode not in MODES:
            raise ValueError("Unknown tunnel mode")
        self.port, self.mode = port, mode
        self.host = host.strip("[]")
        self.provider: str | None = None
        self.status = "off" if mode == "off" else "starting"
        self.public_url: str | None = None
        self.error: str | None = None
        self.process: asyncio.subprocess.Process | None = None
        self.task: asyncio.Task | None = None
        self._stopping = False
        self._spawning: asyncio.Task | None = None

    def snapshot(self) -> dict:
        return {"enabled": self.mode != "off", "provider": self.provider, "status": self.status,
                "public_url": self.public_url, "error": self.error}

    async def start(self) -> None:
        if self.mode == "off" or self.task is not None:
            return
        self._stopping = False
        self.status, self.error = "starting", None
        if self.mode == "auto":
            self.provider = ("cloudflared" if shutil.which("cloudflared") else
                             "localhost.run" if shutil.which("ssh") else None)
        else:
            self.provider = self.mode
        executable = "cloudflared" if self.provider == "cloudflared" else "ssh"
        if self.provider is None or not shutil.which(executable):
            self.status = "error"
            self.error = "Install cloudflared or OpenSSH and add it to PATH, or use --tunnel off."
            logger.error(self.error)
            return
        self.task = asyncio.create_task(self._run(), name="xcard-public-tunnel")

    def _command(self, *, http2: bool = False) -> list[str]:
        target = {"": "127.0.0.1", "0.0.0.0": "127.0.0.1", "::": "::1"}.get(self.host, self.host)
        authority = f"[{target}]" if ":" in target else target
        if self.provider == "cloudflared":
            command = ["cloudflared", "tunnel", "--url", f"http://{authority}:{self.port}", "--no-autoupdate"]
            return command + (["--protocol", "http2"] if http2 else [])
        return ["ssh", "-o", "StrictHostKeyChecking=accept-new", "-o", "ExitOnForwardFailure=yes",
                "-o", "ServerAliveInterval=30", "-o", "BatchMode=yes", "-R",
                f"80:{authority}:{self.port}", "nokey@localhost.run"]

    def _inspect_output(self, text: str, *, eof: bool = False) -> None:
        pattern = PATTERNS.get(self.provider)
        for match in pattern.finditer(text) if pattern else ():
            # A chunk boundary isn't a URL terminator: its suffix may follow.
            if match.end() == len(text) and not eof:
                continue
            url = match.group(0)
            if not self._stopping and url != self.public_url:
                self.public_url, self.status, self.error = url, "running", None
                print(f"X-Card Public URL: {url}", flush=True)

    async def _read_output(self, process) -> None:
        tail = ""
        while raw := await process.stdout.read(8192):
            text = tail + raw.decode(errors="replace")
            self._inspect_output(text)
            tail = text[-self.OUTPUT_BUFFER_SIZE:]
        self._inspect_output(tail, eof=True)

    @staticmethod
    def _close_transport(process) -> None:
        transport = getattr(process, "_transport", None)
        if transport is not None:
            transport.close()

    async def _terminate_process(self, process) -> None:
        if process.returncode is None:
            try:
                process.terminate()
            except ProcessLookupError:
                pass
        try:
            await asyncio.wait_for(process.wait(), timeout=self.STOP_TIMEOUT)
        except TimeoutError:
            if process.returncode is None:
                try:
                    process.kill()
                except ProcessLookupError:
                    pass
            # Closing is a last resort if a broken pipe reader cannot drain.
            self._close_transport(process)
            await asyncio.wait_for(process.wait(), timeout=self.STOP_TIMEOUT)

    async def _run(self) -> None:
        try:
            for attempt in range(2 if self.provider == "cloudflared" else 1):
                if self._stopping:
                    return
                self._spawning = asyncio.create_task(asyncio.create_subprocess_exec(
                    *self._command(http2=bool(attempt)), stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.STDOUT, limit=256 * 1024))
                try:
                    # Cancellation may arrive while the OS is creating a process.
                    # Retain its handle before stop() attempts to terminate it.
                    self.process = await asyncio.shield(self._spawning)
                except asyncio.CancelledError:
                    self.process = await self._spawning
                    raise
                finally:
                    self._spawning = None
                await self._read_output(self.process)
                code = await self.process.wait()
                self._close_transport(self.process)
                self.public_url = None
                if self._stopping:
                    return
                if self.provider == "cloudflared" and attempt == 0:
                    self.status = "starting"
                    continue
                self.status, self.error = "error", f"{self.provider} exited ({code}); check connectivity or try another --tunnel provider."
        except asyncio.CancelledError:
            if self.process is not None:
                self._close_transport(self.process)
                await self._terminate_process(self.process)
            raise
        except Exception as exc:
            if self.process is not None:
                self._close_transport(self.process)
                await self._terminate_process(self.process)
            self.status, self.error, self.public_url = "error", f"Cannot start tunnel: {exc}", None
        if self.error:
            logger.error(self.error)

    async def stop(self) -> None:
        self._stopping = True
        task = self.task
        try:
            # Retain a handle even if stop races OS process creation.
            if self._spawning is not None:
                self.process = await asyncio.shield(self._spawning)
            process = self.process
            if process is not None:
                # Keep _run reading while terminate/wait flushes the pipes.
                await self._terminate_process(process)
            if task is not None:
                if process is None:
                    task.cancel()
                try:
                    await asyncio.wait_for(asyncio.shield(task), timeout=self.STOP_TIMEOUT)
                except Exception:
                    if process is not None:
                        self._close_transport(process)
                    task.cancel()
                    await asyncio.gather(task, return_exceptions=True)
                except asyncio.CancelledError:
                    if not task.cancelled():
                        raise
        except BaseException:
            if self.process is not None:
                self._close_transport(self.process)
                await self._terminate_process(self.process)
            if task is not None:
                task.cancel()
                await asyncio.gather(task, return_exceptions=True)
            raise
        finally:
            if self.process is not None:
                self._close_transport(self.process)
            self.task = self.process = None
            self.status, self.public_url = "off", None
