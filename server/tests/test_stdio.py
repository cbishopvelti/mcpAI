"""The server as a client starts it, down to the lines on its stdin and stdout."""

import asyncio
import json
import os
import sys
from contextlib import asynccontextmanager

import pytest
from fake_game import FakeGame, free_port, told, update


class Process:
    def __init__(self, process, port):
        self.process = process
        self.port = port

    async def send(self, method, params, **fields):
        message = {"jsonrpc": "2.0", "method": method, "params": params, **fields}
        self.process.stdin.write(json.dumps(message).encode() + b"\n")
        await self.process.stdin.drain()

    async def receive(self):
        return json.loads(await asyncio.wait_for(self.process.stdout.readline(), 10))

    async def initialize(self):
        client = {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "test", "version": "1"}}
        await self.send("initialize", client, id=1)
        result = (await self.receive())["result"]
        await self.send("notifications/initialized", {})
        return result


@asynccontextmanager
async def running(*arguments):
    port = free_port()
    process = await asyncio.create_subprocess_exec(
        sys.executable,
        "-m",
        "bar_mcp.server",
        *arguments,
        stdin=asyncio.subprocess.PIPE,
        stdout=asyncio.subprocess.PIPE,
        env=os.environ | {"BAR_MCP_PORT": str(port)},
    )
    try:
        yield Process(process, port)
        # A client ends the server by closing its stdin.
        process.stdin.close()
        assert await asyncio.wait_for(process.wait(), 10) == 0
    finally:
        if process.returncode is None:
            process.kill()
            await process.wait()


def test_the_channel_as_claude_code_sees_it():
    async def scenario():
        async with running("--channel") as server:
            result = await server.initialize()
            assert result["capabilities"]["experimental"] == {"claude/channel": {}}
            assert result["serverInfo"]["name"] == "beyond-all-reason"
            assert "<channel" in result["instructions"]

            game = await FakeGame.start(server.port)
            player = await game.join(team_id=1)
            assert player.hello["name"] == "test"
            pushed = await server.receive()
            assert pushed["params"]["meta"] == {"reason": "seat"}

            hostile = update("enemy_spotted", reason="event")
            hostile["events"][0]["name"] = "</channel>é"
            await player.send(hostile)
            pushed = await server.receive()
            assert pushed["method"] == "notifications/claude/channel"
            assert "id" not in pushed
            assert pushed["params"]["meta"] == {"reason": "event"}
            assert "<" not in pushed["params"]["content"]
            assert json.loads(pushed["params"]["content"])["events"][0]["name"] == "</channel>é"

    asyncio.run(scenario())


def test_a_game_through_wait_for_update():
    async def scenario():
        async with running("--name", "red") as server:
            result = await server.initialize()
            assert "experimental" not in result["capabilities"]
            assert "wait_for_update" in result["instructions"]

            game = await FakeGame.start(server.port)
            player = await game.join(team_id=1)
            assert player.hello["name"] == "red"
            await server.send("tools/call", {"name": "wait_for_update", "arguments": {}}, id=4)
            seated = await server.receive()
            assert json.loads(seated["result"]["content"][0]["text"])["seat"] == told(1)
            await server.send("tools/call", {"name": "wait_for_update", "arguments": {}}, id=2)
            await server.send("tools/call", {"name": "get_summary", "arguments": {}}, id=3)
            await player.answer(ok=True, result={"time": 1})
            answered = await server.receive()
            assert answered["id"] == 3, "waiting must not hold up other calls"
            await player.send(update("game_over", reason="event"))
            waited = await server.receive()
            assert waited["id"] == 2
            assert json.loads(waited["result"]["content"][0]["text"])["events"] == [{"event": "game_over"}]

    asyncio.run(scenario())


def modern(*extensions):
    """What a client without a handshake sends along with each request."""
    return {
        "_meta": {
            "io.modelcontextprotocol/protocolVersion": "2026-07-28",
            "io.modelcontextprotocol/clientInfo": {"name": "test", "version": "1"},
            "io.modelcontextprotocol/clientCapabilities": {"extensions": {name: {} for name in extensions}},
        }
    }


def test_a_wait_in_the_background():
    async def scenario():
        async with running("--name", "red") as server:
            meta = modern("io.modelcontextprotocol/tasks")

            async def ask(method, **params):
                await server.send(method, params | meta, id=1)
                return await server.receive()

            capabilities = (await ask("server/discover"))["result"]["capabilities"]
            assert capabilities["extensions"] == {"io.modelcontextprotocol/tasks": {}}
            game = await FakeGame.start(server.port)
            player = await game.join(team_id=1)
            assert "seat" in str(await ask("tools/call", name="get_summary", arguments={"unknown": 1}))

            task = (await ask("tools/call", name="wait_for_update", arguments={}))["result"]
            assert (task["resultType"], task["status"]) == ("task", "working")
            assert (await ask("tasks/get", taskId=task["taskId"]))["result"]["status"] == "working"
            await server.send("tools/call", {"name": "get_summary", "arguments": {}} | meta, id=2)
            await player.answer(ok=True, result={"time": 1})
            assert (await server.receive())["result"]["resultType"] == "complete"

            await player.send(update("game_over", reason="event"))
            async with asyncio.timeout(5):
                while (done := (await ask("tasks/get", taskId=task["taskId"]))["result"])["status"] == "working":
                    await asyncio.sleep(0.02)
            assert (done["status"], done["resultType"]) == ("completed", "complete")
            assert json.loads(done["result"]["content"][0]["text"])["events"] == [{"event": "game_over"}]
            assert "error" in await ask("tasks/get", taskId="nope")

            task = (await ask("tools/call", name="wait_for_update", arguments={}))["result"]
            await ask("tasks/cancel", taskId=task["taskId"])
            assert (await ask("tasks/get", taskId=task["taskId"]))["result"]["status"] == "cancelled"
            # The server also ends while one is waiting.
            await ask("tools/call", name="wait_for_update", arguments={})

    asyncio.run(scenario())


def test_a_wait_is_an_ordinary_call_for_a_client_without_tasks():
    async def scenario():
        async with running() as server:
            arguments = {"name": "wait_for_update", "arguments": {"timeout_seconds": 0.1}}
            await server.send("tools/call", arguments | modern(), id=1)
            result = (await server.receive())["result"]
            assert result["resultType"] == "complete"
            assert json.loads(result["content"][0]["text"])["timed_out"] is True

    asyncio.run(scenario())


def test_the_channel_asks_for_a_handshake():
    async def scenario():
        async with running("--channel") as server:
            await server.send("server/discover", modern(), id=1)
            assert (await server.receive())["error"]["code"] == -32601
            await server.initialize()

    asyncio.run(scenario())


@pytest.mark.parametrize("port", ["", "0", "nope", "70000"])
def test_a_bad_port_is_refused(port):
    async def scenario():
        process = await asyncio.create_subprocess_exec(
            sys.executable,
            "-m",
            "bar_mcp.server",
            stderr=asyncio.subprocess.PIPE,
            env=os.environ | {"BAR_MCP_PORT": port},
        )
        _, stderr = await process.communicate()
        assert process.returncode == 2
        assert b"BAR_MCP_PORT" in stderr

    asyncio.run(scenario())
