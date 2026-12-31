"""The launcher, which swaps the server behind a client that stays connected."""

import asyncio
import json
import os
import shutil
import subprocess
import sys
from contextlib import asynccontextmanager
from pathlib import Path

import pytest
from fake_game import FakeGame, free_port, told, update
from test_stdio import Process, modern

PROJECT = Path(__file__).resolve().parents[1]
CHANGED = "notifications/tools/list_changed"


class Client(Process):
    """A client whose server runs from a copy of the code, which the test may update."""

    def __init__(self, process, port, project):
        super().__init__(process, port)
        self.code = project / "src" / "bar_mcp"
        self.last_id = 100

    def edit(self, file, old, new):
        path = self.code / file
        text = path.read_text()
        assert old in text
        path.write_text(text.replace(old, new, 1))

    def rename_guide(self):
        """An update that gives a tool another name."""
        self.edit("tools.py", '"get_guide": GetGuide', '"read_guide": GetGuide')

    async def call(self, tool, **arguments):
        self.last_id += 1
        await self.send("tools/call", {"name": tool, "arguments": arguments}, id=self.last_id)
        return self.last_id

    async def result(self, request_id):
        answer = await self.receive()
        assert answer.get("id") == request_id, answer
        return [json.loads(item["text"]) for item in answer["result"]["content"]]


@asynccontextmanager
async def running(tmp_path, *arguments):
    shutil.copytree(PROJECT / "src", tmp_path / "src", ignore=shutil.ignore_patterns("__pycache__"))
    port = free_port()
    environment = os.environ | {
        "BAR_MCP_PORT": str(port),
        "BAR_MCP_POLL_SECONDS": "0.1",
        "PYTHONPATH": str(tmp_path / "src"),
        # Two versions of a file within a second and of one size would look the same to its cache.
        "PYTHONDONTWRITEBYTECODE": "1",
    }
    process = await asyncio.create_subprocess_exec(
        sys.executable,
        "-m",
        "bar_mcp.launcher",
        *arguments,
        stdin=asyncio.subprocess.PIPE,
        stdout=asyncio.subprocess.PIPE,
        env=environment,
        limit=2**24,
    )
    try:
        yield Client(process, port, tmp_path)
        process.stdin.close()
        assert await asyncio.wait_for(process.wait(), 10) == 0
    finally:
        if process.returncode is None:
            process.kill()
            await process.wait()


async def list_tools(client):
    await client.send("tools/list", {}, id=1)
    return {tool["name"] for tool in (await client.receive())["result"]["tools"]}


async def join_match(client, game, **more):
    request = await client.call("join", name="red", code="4827", **more)
    player = await game.join(team_id=1)
    assert player.hello["client_key"] == "4827"
    assert (await client.result(request))[0]["seat"] == told(1)
    return player


def test_an_update_waits_for_the_end_of_the_match(tmp_path):
    async def scenario():
        async with running(tmp_path, "--chats") as client:
            assert (await client.initialize())["capabilities"]["tools"] == {"listChanged": True}
            assert "get_guide" in await list_tools(client)
            game = await FakeGame.start(client.port)
            player = await join_match(client, game)

            client.rename_guide()
            await asyncio.sleep(0.6)
            request = await client.call("get_guide", player="red")
            await player.answer(ok=True, result={"old": True})
            assert await client.result(request) == [{"old": True}]

            await player.send(update("game_over", reason="event"))
            assert (await client.result(await client.call("wait_for_update", player="red")))[0]["reason"] == "event"
            waiting = await client.call("wait_for_update", player="red")
            game.server.close()
            await player.leave()
            waited = (await client.result(waiting))[0]
            assert waited["timed_out"] and "wait_for_update again" in waited["next_step"]
            assert (await client.receive())["method"] == CHANGED

            waiting = await client.call("wait_for_update", player="red")
            game = await FakeGame.start(client.port, game_id="match 2")
            player = await game.join(team_id=2)
            assert (player.hello["name"], player.hello["client_key"]) == ("red", "4827")
            news, notice = await client.result(waiting)
            assert news["seat"] == told(2)
            assert notice["server_updated"]["tools"] == ["read_guide"]

            tools = (await client.result(await client.call("call_tool", player="red")))[0]["tools"]
            assert [tool["name"] for tool in tools] == ["read_guide"]
            assert "player" in tools[0]["inputSchema"]["properties"]
            request = await client.call("call_tool", player="red", name="read_guide", arguments={})
            assert (await player.answer(ok=True, result={"new": True}))["method"] == "read_guide"
            assert await client.result(request) == [{"new": True}]
            assert "read_guide" in await list_tools(client)

    asyncio.run(scenario())


def test_a_restart_in_a_match_keeps_the_team(tmp_path):
    async def scenario():
        async with running(tmp_path, "--chats") as client:
            await client.initialize()
            await list_tools(client)
            game = await FakeGame.start(client.port)
            player = await join_match(client, game)
            await player.send(update("unit_finished"))
            request = await client.call("get_summary", player="red")
            await player.answer(ok=True, result={})  # the update is there by now
            await client.result(request)

            running_call = await client.call("get_summary", player="red")
            asked = await player.receive()
            environment = os.environ | {"PYTHONPATH": str(tmp_path / "src")}
            command = [sys.executable, "-m", "bar_mcp.launcher", "--restart"]
            await asyncio.to_thread(subprocess.run, command, env=environment, check=True)
            await asyncio.sleep(1.5)
            late_call = await client.call("wait_for_update", player="red")
            await player.send({"type": "response", "id": asked["id"], "ok": True, "result": {"time": 9}})
            assert await client.result(running_call) == [{"time": 9}]
            assert (await client.receive())["method"] == CHANGED
            assert (await client.result(late_call))[0]["events"] == [{"event": "unit_finished"}]
            again = await game.join(team_id=1)
            assert again.hello["previous"] == {"game_id": "match 1", "team_id": 1}
            assert again.hello["client_key"] == "4827"
            request = await client.call("get_summary", player="red")
            await again.answer(ok=True, result={"time": 10})
            assert await client.result(request) == [{"time": 10}], "the team is no news"

    asyncio.run(scenario())


def test_a_broken_update_leaves_the_old_server(tmp_path):
    async def scenario():
        async with running(tmp_path) as client:
            await client.initialize()
            client.edit("tools.py", "import inspect", "import inspect oops")
            await asyncio.sleep(1.5)
            assert "get_guide" in await list_tools(client)
            client.edit("tools.py", "import inspect oops", "import inspect")
            client.rename_guide()
            assert (await client.receive())["method"] == CHANGED
            assert "read_guide" in await list_tools(client)

    asyncio.run(scenario())


def test_a_client_without_a_handshake(tmp_path):
    async def scenario():
        async with running(tmp_path) as client:
            await client.send("tools/list", modern(), id=1)
            assert "get_guide" in json.dumps(await client.receive())
            client.rename_guide()
            await asyncio.sleep(2)
            await client.send("tools/list", modern(), id=2)
            answer = await client.receive()
            assert answer["id"] == 2
            assert "read_guide" in json.dumps(answer)

    asyncio.run(scenario())


def test_a_server_that_fails_ends_the_launcher(tmp_path):
    result = subprocess.run(
        [sys.executable, "-m", "bar_mcp.launcher"],
        env=os.environ | {"BAR_MCP_PORT": "nope"},
        stdin=subprocess.PIPE,
        capture_output=True,
        timeout=20,
        check=False,
    )
    assert result.returncode == 2
    assert b"BAR_MCP_PORT" in result.stderr


@pytest.mark.parametrize("option", ["--help", "--install-lobby=/nowhere"])
def test_the_other_commands_pass_through(option):
    result = subprocess.run([sys.executable, "-m", "bar_mcp.launcher", option], capture_output=True, timeout=20, check=False)
    assert b"install-lobby" in result.stdout or b"/nowhere" in result.stderr
