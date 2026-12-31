"""What the MCP client starts: it runs the real server as a process of its own, and swaps in a new one after an update.

The client keeps this process, and with it the connection, so nothing in it changes until the client restarts. Keep it small,
and put what may need an update in the server.
"""

from __future__ import annotations

import asyncio
import json
import logging
import os
import subprocess
import sys
import threading
from collections.abc import Callable
from pathlib import Path
from typing import Any

logger = logging.getLogger(__name__)

PACKAGE = Path(__file__).resolve().parent
PROJECT = PACKAGE.parents[1]
LOCK_FILE = PROJECT / "uv.lock"
# `--restart` touches it, and every launcher looks at it.
RESTART_FILE = PROJECT / ".restart"
POLL_SECONDS = float(os.environ.get("BAR_MCP_POLL_SECONDS", "2"))
START_TIMEOUT = 60.0
STATUS_TIMEOUT = 10.0
# Longer than the server gives its running calls.
HAND_OVER_TIMEOUT = 45.0
MAX_LINE = 64 * 1024 * 1024
TOOLS_CHANGED = "notifications/tools/list_changed"

# What the launcher and the server say to each other, between the client's messages.
STATUS = "bar_mcp/status"
HAND_OVER = "bar_mcp/hand_over"
TAKE_OVER = "bar_mcp/take_over"


class ServerFailure(Exception):
    pass


def encode(message: dict[str, Any]) -> bytes:
    return json.dumps(message, ensure_ascii=False, separators=(",", ":")).encode() + b"\n"


def parse(line: bytes) -> dict[str, Any]:
    try:
        message = json.loads(line)
    except ValueError:
        return {}
    return message if isinstance(message, dict) else {}


def look(*paths: Path) -> dict[str, tuple[int, int]]:
    """What tells whether one of the files has changed."""
    seen = {}
    for path in paths:
        try:
            stat = path.stat()
        except OSError:
            continue
        seen[str(path)] = (stat.st_mtime_ns, stat.st_size)
    return seen


def look_at_code() -> dict[str, tuple[int, int]]:
    return look(LOCK_FILE, *PACKAGE.rglob("*.py"))


class Worker:
    """One run of the server."""

    def __init__(self, process: asyncio.subprocess.Process, on_line: Callable[[bytes, dict[str, Any]], None]) -> None:
        self.process = process
        self._on_line = on_line
        self._last_id = 0
        self._answers: dict[str, asyncio.Future[Any]] = {}
        self.reading = asyncio.create_task(self._read())

    @classmethod
    async def start(cls, arguments: list[str], on_line: Callable[[bytes, dict[str, Any]], None]) -> Worker:
        process = await asyncio.create_subprocess_exec(
            sys.executable,
            "-m",
            "bar_mcp.server",
            *arguments,
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            limit=MAX_LINE,
        )
        return cls(process, on_line)

    async def send(self, line: bytes) -> None:
        try:
            self.process.stdin.write(line)
            await self.process.stdin.drain()
        except (BrokenPipeError, ConnectionResetError):
            pass  # `reading` ends then

    async def ask(self, method: str, params: dict[str, Any], seconds: float) -> Any:
        """Send a request of the launcher's own, and return the result."""
        self._last_id += 1
        request_id = f"launcher-{self._last_id}"
        answer = self._answers[request_id] = asyncio.get_running_loop().create_future()
        try:
            await self.send(encode({"jsonrpc": "2.0", "id": request_id, "method": method, "params": params}))
            async with asyncio.timeout(seconds):
                await asyncio.wait({answer, self.reading}, return_when=asyncio.FIRST_COMPLETED)
            if not answer.done():
                raise ServerFailure("it ended")
            message = answer.result()
        except TimeoutError:
            raise ServerFailure(f"it did not answer {method} within {seconds:g} seconds") from None
        finally:
            del self._answers[request_id]
        if "error" in message:
            raise ServerFailure(f"{method}: {message['error'].get('message')}")
        return message.get("result")

    async def _read(self) -> None:
        while line := await self.process.stdout.readline():
            message = parse(line)
            answer = self._answers.get(message["id"]) if isinstance(message.get("id"), str) else None
            if answer is None:
                self._on_line(line, message)
            elif not answer.done():
                answer.set_result(message)

    async def stop(self) -> int:
        """End it as a client would, or by force."""
        self.process.stdin.close()
        try:
            async with asyncio.timeout(5):
                return await self.process.wait()
        except TimeoutError:
            self.process.kill()
            return await self.process.wait()


class Launcher:
    def __init__(self, arguments: list[str]) -> None:
        self._arguments = arguments
        self._worker: Worker | None = None
        # Held during a swap, so that what the client sends meanwhile goes to the new server.
        self._sending = asyncio.Lock()
        self._initialize: dict[str, Any] | None = None
        self._initialized: bytes | None = None
        self._pending: dict[Any, str] = {}  # the methods of the client's requests that have no answer yet
        self._first_tools: list[Any] | None = None
        self._tools: list[Any] | None = None
        self._code = look_at_code()
        self._installed = look(LOCK_FILE)
        self._restart = look(RESTART_FILE)

    async def run(self) -> int:
        """Serve until the client closes stdin or the server ends. Returns the exit code."""
        self._worker = await Worker.start(self._arguments, self._forward_to_client)
        lines = read_stdin()
        tasks = [asyncio.create_task(self._forward_to_server(lines)), asyncio.create_task(self._watch_files())]
        ended = asyncio.create_task(self._wait_for_end())
        try:
            await asyncio.wait({tasks[0], ended}, return_when=asyncio.FIRST_COMPLETED)
        finally:
            for task in (*tasks, ended):
                task.cancel()
            await asyncio.gather(*tasks, ended, return_exceptions=True)
        return await self._worker.stop()

    async def _wait_for_end(self) -> None:
        """Return when the server ends by itself, which no swap makes good."""
        while True:
            worker = self._worker
            await asyncio.wait({worker.reading})
            async with self._sending:
                if worker is self._worker:
                    return

    async def _forward_to_server(self, lines: asyncio.Queue[bytes]) -> None:
        while line := await lines.get():
            async with self._sending:
                message = parse(line)
                method = message.get("method")
                if method == "initialize":
                    self._initialize = message
                elif method == "notifications/initialized":
                    self._initialized = line
                elif method == "notifications/cancelled":
                    self._pending.pop((message.get("params") or {}).get("requestId"), None)
                if method is not None and "id" in message:
                    self._pending[message["id"]] = method
                await self._worker.send(line)

    def _forward_to_client(self, line: bytes, message: dict[str, Any]) -> None:
        if "method" not in message and "id" in message:
            method = self._pending.pop(message["id"], None)
            if method == "tools/list" and "result" in message:
                self._tools = message["result"].get("tools")
                self._first_tools = self._first_tools or self._tools
        sys.stdout.buffer.write(line)
        sys.stdout.buffer.flush()

    async def _watch_files(self) -> None:
        tried, before = self._code, self._code
        while True:
            await asyncio.sleep(POLL_SECONDS)
            restart = look(RESTART_FILE)
            asked = restart != self._restart
            code = look_at_code()
            # An update writes one file after another.
            is_new = code != tried and code == before
            before = code
            if not asked and not is_new:
                continue
            try:
                if not asked and (await self._worker.ask(STATUS, {}, STATUS_TIMEOUT))["in_match"]:
                    continue
                if await self._swap(force=asked):
                    logger.info("The new server has taken over.")
                else:
                    continue
            except (ServerFailure, OSError) as error:
                logger.error("Could not start the new server, so the old one goes on: %s", error)
            self._restart = restart
            tried = code

    async def _swap(self, *, force: bool) -> bool:
        """Put a new server in the place of the old one. Returns whether the old one let go."""
        await self._install()
        new = await Worker.start(self._arguments, self._forward_to_client)
        try:
            if self._initialize is not None:
                await new.ask("initialize", self._initialize.get("params") or {}, START_TIMEOUT)
            await new.ask(STATUS, {}, START_TIMEOUT)
            async with self._sending:
                state = await self._end_old(force)
                if state is None:
                    await new.stop()
                    return False
                old, self._worker = self._worker, new
                await asyncio.gather(old.stop(), self._begin_new(new, state))
        except BaseException:
            if self._worker is not new:
                new.process.kill()
            raise
        return True

    async def _end_old(self, force: bool) -> dict[str, Any] | None:
        """What the old server passes on, or None if a match has begun."""
        old = self._worker
        try:
            answer = await old.ask(HAND_OVER, {"force": force}, HAND_OVER_TIMEOUT)
            if answer.get("in_match"):
                return None
            async with asyncio.timeout(5):
                while self._pending:
                    await asyncio.sleep(0.01)
            return answer
        except (ServerFailure, TimeoutError) as error:
            logger.warning("The old server did not finish: %s", error)
            answer = {}
        old.process.kill()
        await old.reading
        for request_id in list(self._pending):
            failure = {"code": -32603, "message": "The server restarted before it answered. Try again."}
            message = {"jsonrpc": "2.0", "id": request_id, "error": failure}
            self._forward_to_client(encode(message), message)
        return answer

    async def _begin_new(self, new: Worker, state: dict[str, Any]) -> None:
        try:
            await new.ask(TAKE_OVER, {"state": state.get("state"), "known_tools": self._first_tools}, START_TIMEOUT)
        except ServerFailure as error:
            logger.error("The new server could not go on where the old one was: %s", error)
        if self._initialized is not None:
            await new.send(self._initialized)
            if self._tools is not None:
                message = {"jsonrpc": "2.0", "method": TOOLS_CHANGED}
                self._forward_to_client(encode(message), message)

    async def _install(self) -> None:
        """Bring the packages up to date, as `uv run` did at the start."""
        uv, lock = os.environ.get("UV"), look(LOCK_FILE)
        if lock == self._installed or not uv:
            return
        process = await asyncio.create_subprocess_exec(
            uv, "sync", "--quiet", "--directory", str(PROJECT), stdin=subprocess.DEVNULL, stdout=sys.stderr
        )
        if await process.wait() != 0:
            raise ServerFailure("uv could not install its packages")
        self._installed = lock


def read_stdin() -> asyncio.Queue[bytes]:
    """The lines from the client, with an empty one at the end. Windows can only read them in a thread."""
    lines: asyncio.Queue[bytes] = asyncio.Queue()
    loop = asyncio.get_running_loop()

    def read() -> None:
        line = b"-"
        while line:
            line = sys.stdin.buffer.readline()
            try:
                loop.call_soon_threadsafe(lines.put_nowait, line)
            except RuntimeError:
                return  # the loop has ended

    threading.Thread(target=read, daemon=True).start()
    return lines


def main() -> None:
    arguments = sys.argv[1:]
    if "--restart" in arguments:
        RESTART_FILE.touch()
        print("Every running server restarts within a few seconds, and the chats go on.")
        return
    if any(argument in ("-h", "--help") or argument.startswith("--install-lobby") for argument in arguments):
        from bar_mcp import server

        server.main()
        return
    logging.basicConfig(stream=sys.stderr, level=logging.INFO, format="%(levelname)s %(name)s: %(message)s")
    code = asyncio.run(Launcher(arguments).run())
    sys.stdout.flush()
    os._exit(code)  # the thread may still wait for stdin


if __name__ == "__main__":
    main()
