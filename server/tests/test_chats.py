"""One server that many chats share, as in Claude Desktop."""

import asyncio
from contextlib import asynccontextmanager

import pytest
from fake_game import FakeGame, free_port, seat, told, update
from mcp.client import Client
from test_bridge import call

from bar_mcp import chats, server
from bar_mcp.chats import ChatServer
from bar_mcp.game import Seat


@pytest.fixture(autouse=True)
def quick_join(monkeypatch):
    monkeypatch.setattr(server, "JOIN_SECONDS", 0.3)


@asynccontextmanager
async def server_for(port):
    server = ChatServer(port)
    playing = asyncio.create_task(server.play())
    try:
        async with Client(server) as client:
            yield client
    finally:
        playing.cancel()
        await asyncio.gather(playing, return_exceptions=True)


async def join(client, game, team_id, **arguments):
    """A chat joins, and the game gives it a team."""
    result, player = await asyncio.gather(call(client, "join", **arguments), game.join(team_id=team_id))
    return result, player


def test_every_tool_but_join_asks_who_calls():
    async def scenario():
        async with server_for(free_port()) as client:
            tools = {tool.name: tool.input_schema for tool in (await client.list_tools()).tools}
            assert "player" not in tools.pop("join")["properties"]
            assert all(schema["required"][0] == "player" for schema in tools.values())
            assert "call join first" in await call(client, "get_summary")
            assert "no player 'red' any more" in await call(client, "get_summary", player="red")

    asyncio.run(scenario())


def test_nobody_is_in_the_game_before_a_chat_joins():
    async def scenario():
        game = await FakeGame.start()
        async with server_for(game.port) as client:
            await client.list_tools()
            await asyncio.sleep(0.1)
            assert game.players.empty()
        game.server.close()

    asyncio.run(scenario())


def test_each_chat_plays_its_own_team():
    async def scenario():
        game = await FakeGame.start()
        async with server_for(game.port) as client:
            red_result, red = await join(client, game, 1, name="Claude")
            blue_result, blue = await join(client, game, 2, name="Claude", help_user=True)
            assert red_result == {"player": "Claude", "reason": "seat", "seat": told(1)}
            assert blue_result == {"player": "Claude 2", "reason": "seat", "seat": told(2)}
            assert red.hello["client_key"] != blue.hello["client_key"]
            assert "own_team" not in red.hello and blue.hello["own_team"] is True

            result, request = await asyncio.gather(
                call(client, "get_unit", player="Claude 2", unit_id=5), blue.answer(ok=True, result={"unit_id": 5})
            )
            assert result == {"unit_id": 5} and request["params"] == {"unit_id": 5}
            await red.send(update(time=1))
            await blue.send(update(time=2))
            for name, time in (("Claude", 1), ("Claude 2", 2)):
                assert (await call(client, "wait_for_update", player=name))["summary"] == {"time": time}
        game.server.close()

    asyncio.run(scenario())


def test_a_chat_that_joins_again_leaves_its_earlier_player():
    async def scenario():
        game = await FakeGame.start()
        async with server_for(game.port) as client:
            _, first = await join(client, game, 1, name="red")
            result, _ = await join(client, game, 0, name="red", help_user=True, replaces="red")
            assert result["player"] == "red" and result["seat"] == told(0)
            assert await first.receive() is None
        game.server.close()

    asyncio.run(scenario())


def test_a_code_is_for_one_player():
    async def scenario():
        game = await FakeGame.start()
        async with server_for(game.port) as client:
            assert "code" in await call(client, "join", name="red", code="48271")
            result, first = await join(client, game, 1, name="red", code=4827)
            assert result["player"] == "red" and first.hello["client_key"] == "4827"

            # The chat forgets to pass `replaces`.
            result, second = await join(client, game, 1, name="red", code="4827")
            assert result == {"player": "red 2", "reason": "seat", "seat": told(1)}
            assert second.hello["client_key"] == "4827"
            assert await first.receive() is None
            assert "was used to join again" in await call(client, "get_summary", player="red")

            _, other = await join(client, game, 2, name="blue", code="1605")
            assert other.hello["client_key"] == "1605"
        game.server.close()

    asyncio.run(scenario())


def test_joining_before_the_match_waits_for_a_team():
    async def scenario():
        game = await FakeGame.start()
        async with server_for(game.port) as client:
            result, player = await join(client, game, None, name="red")
            assert result["player"] == "red" and "You have no team. Wait." in result["problem"]
            await player.send(seat(3))
            assert (await call(client, "wait_for_update", player="red"))["seat"] == told(3)
        game.server.close()

    asyncio.run(scenario())


def test_a_name_has_the_same_key_in_another_run_of_the_server():
    async def scenario():
        game = await FakeGame.start()
        keys = []
        for _ in range(2):
            async with server_for(game.port) as client:
                _, player = await join(client, game, 1, name="red")
                keys.append(player.hello["client_key"])
        assert keys[0] == keys[1]
        game.server.close()

    asyncio.run(scenario())


def test_a_chat_leaves_when_told_or_when_silent(monkeypatch):
    monkeypatch.setattr(chats, "IDLE_SECONDS", 0.3)

    async def scenario():
        game = await FakeGame.start()
        async with server_for(game.port) as client:
            _, red = await join(client, game, 1, name="red")
            assert await call(client, "leave", player="red") == {"left": True}
            assert await red.receive() is None

            _, blue = await join(client, game, 1, name="blue")
            _, green = await join(client, game, 2, name="green", code="4827")
            # Waiting is not silence.
            assert (await call(client, "wait_for_update", player="blue", timeout_seconds=1))["timed_out"]
            assert await blue.receive() is None
            await green.send(update(time=1))
            assert (await call(client, "wait_for_update", player="green"))["summary"] == {"time": 1}
            assert "Call join again" in await call(client, "get_map", player="blue")
        game.server.close()

    asyncio.run(scenario())


def test_a_wait_is_long_only_for_a_chat_alone_in_a_match():
    async def scenario():
        game = await FakeGame.start()
        server = ChatServer(game.port)
        playing = asyncio.create_task(server.play())
        async with Client(server) as client:
            await join(client, game, None, name="red")
            red = server._players["red"].game
            assert server._choose_wait(red) == chats.SHARED_WAIT_SECONDS
            red.inbox.set_seat(Seat("match 1", "Test", 1, "Red"))
            assert server._choose_wait(red) > chats.SHARED_WAIT_SECONDS
            await join(client, game, 2, name="blue")
            assert server._choose_wait(red) == chats.SHARED_WAIT_SECONDS
        playing.cancel()
        await asyncio.gather(playing, return_exceptions=True)
        game.server.close()

    asyncio.run(scenario())
