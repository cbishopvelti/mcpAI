"""The server in this process, between an MCP client and a fake game."""

import asyncio
import json
import re
from contextlib import asynccontextmanager
from pathlib import Path

import pytest
from fake_game import FakeGame, free_port, seat, told, update
from mcp.client import Client
from mcp.types import Implementation

from bar_mcp import game as game_module
from bar_mcp import server as server_module
from bar_mcp.game import Game, Inbox
from bar_mcp.server import BridgeServer
from bar_mcp.tools import METHODS


@pytest.fixture(autouse=True)
def quick_retries(monkeypatch):
    monkeypatch.setattr(game_module, "RETRY_DELAY", 0.02)
    monkeypatch.setattr(game_module, "REJECTED_RETRY_DELAY", 0.02)


@asynccontextmanager
async def server_for(port, outbox=None, **options):
    """An MCP client of a server that plays on `port`. Channel notifications go to `outbox`."""
    server = BridgeServer(Game(port), **options)
    background = [asyncio.create_task(server.play())]
    if outbox is not None:
        background.append(asyncio.create_task(server.push_updates(outbox)))
    try:
        async with Client(server, client_info=Implementation(name="claude-code", version="1")) as client:
            await client.list_tools()
            yield client
    finally:
        for task in background:
            task.cancel()
        await asyncio.gather(*background, return_exceptions=True)


@asynccontextmanager
async def match(**options):
    """A client whose LLM plays team 1 and knows it, and the game's end of its connection."""
    game = await FakeGame.start()
    async with server_for(game.port, **options) as client:
        player = await game.join(team_id=1)
        if "outbox" in options:
            assert json.loads((await options["outbox"].next())["content"]) == {"seat": told(1)}
        else:
            assert await call(client, "wait_for_update") == {"reason": "seat", "seat": told(1)}
        yield game, player, client
    game.server.close()


async def call(client, tool, **arguments):
    """The tool's result, or its error text."""
    result = await asyncio.wait_for(client.call_tool(tool, arguments), 10)
    text = result.content[0].text
    return text if result.is_error else json.loads(text)


async def until(condition):
    async with asyncio.timeout(5):
        while not condition():
            await asyncio.sleep(0.01)


def test_there_is_a_tool_for_each_method_in_the_readme():
    readme = (Path(__file__).parents[2] / "modules/mcp_bridge/README.md").read_text(encoding="utf-8")
    methods = readme[readme.index("## Methods") : readme.index("An order is")]
    assert set(re.findall(r"^\| `(\w+)`", methods, re.MULTILINE)) == set(METHODS)


@pytest.mark.parametrize("channel", [False, True])
def test_wait_for_update_is_only_offered_without_the_channel(channel):
    async def scenario():
        async with server_for(free_port(), channel=channel) as client:
            names = {tool.name for tool in (await client.list_tools()).tools}
            assert names == set(METHODS) | {"join", "call_tool"} | (set() if channel else {"wait_for_update"})
            experimental = client.server_capabilities.experimental
            assert experimental == ({"claude/channel": {}} if channel else None)

    asyncio.run(scenario())


def test_a_tool_call_reaches_the_game_and_its_result_comes_back():
    async def scenario():
        async with match() as (_, player, client):
            result, request = await asyncio.gather(
                call(client, "list_units", scope="enemy", x=10, z=20.5, radius=300),
                player.answer(ok=True, result={"units": [], "total": 0}),
            )
            assert result == {"units": [], "total": 0}
            assert request["method"] == "list_units"
            assert request["params"] == {"scope": "enemy", "x": 10, "z": 20.5, "radius": 300}
            await asyncio.gather(call(client, "get_summary"), player.answer(ok=True, result={}))
            assert player.activity[-3:] == [True, False, True]

    asyncio.run(scenario())


def test_orders_leave_out_what_was_not_given():
    async def scenario():
        async with match() as (_, player, client):
            order = {"unit_ids": [1, 2], "command": "build", "name": "armmex", "x": 5, "z": 6}
            _, request = await asyncio.gather(
                call(client, "give_orders", orders=[order]), player.answer(ok=True, result={"results": []})
            )
            assert request["params"] == {"orders": [order]}

    asyncio.run(scenario())


def test_standing_orders_reach_the_game_as_given():
    async def scenario():
        async with match() as (_, player, client):
            attack = {"count": 10, "x": 5, "z": 6, "target_x": 7, "target_z": 8, "repeat": True}
            group = {"group": "army", "join_from": [9], "avoid_guns": {}, "attack_when_gathered": attack}
            _, request = await asyncio.gather(call(client, "set_group", **group), player.answer(ok=True, result={}))
            assert request["method"] == "set_group"
            assert request["params"] == group

    asyncio.run(scenario())


def test_a_script_reaches_the_game_as_written():
    async def scenario():
        async with match() as (_, player, client):
            script = {"group": "raid", "name": "go", "description": "x", "code": "wait(1)", "args": {"spots": [[1, 2]], "name": None}}
            _, request = await asyncio.gather(call(client, "run_script", **script), player.answer(ok=True, result={}))
            assert request["params"] == script

    asyncio.run(scenario())


def test_float32_noise_is_rounded_away():
    async def scenario():
        async with match() as (_, player, client):
            asked = asyncio.create_task(call(client, "get_summary"))
            request = await player.receive()
            await player.send_line(
                b'{"type":"response","id":%d,"ok":true,"result":{"health":0.34999999403954,"time":12.0}}' % request["id"]
            )
            assert await asked == {"health": 0.35, "time": 12}

    asyncio.run(scenario())


def test_the_llm_reads_the_games_error():
    async def scenario():
        async with match() as (_, player, client):
            result, _ = await asyncio.gather(
                call(client, "get_unit", unit_id=9), player.answer(ok=False, error="Unit 9 is not visible")
            )
            assert result == "Unit 9 is not visible"

    asyncio.run(scenario())


def test_mistakes_are_caught_before_the_game():
    async def scenario():
        async with server_for(free_port()) as client:
            assert "orders.0.command" in await call(client, "give_orders", orders=[{"unit_ids": [1], "command": "fly"}])
            assert "units: Extra inputs" in await call(client, "get_summary", units=1)
            assert "no tool named" in await call(client, "win")

    asyncio.run(scenario())


def test_a_silent_game_times_out(monkeypatch):
    monkeypatch.setattr(game_module, "REQUEST_TIMEOUT", 0.05)

    async def scenario():
        async with match() as (_, player, client):
            assert "did not answer" in await call(client, "get_summary")
            late = await player.receive()
            await player.send({"type": "response", "id": late["id"], "ok": True, "result": "late"})
            result, _ = await asyncio.gather(call(client, "get_map"), player.answer(ok=True, result="map"))
            assert result == "map"

    asyncio.run(scenario())


def test_wait_for_update_blocks_until_one_comes():
    async def scenario():
        async with match() as (_, player, client):
            waiting = asyncio.create_task(call(client, "wait_for_update"))
            await asyncio.sleep(0.1)
            assert not waiting.done()
            await player.send(update("under_attack", reason="event", time=7))
            assert await waiting == {
                "reason": "event",
                "summary": {"time": 7},
                "events": [{"event": "under_attack"}],
            }

    asyncio.run(scenario())


def test_the_llm_is_to_tell_the_user_once_that_the_match_has_started():
    async def scenario():
        async with match() as (_, player, client):
            await player.send(update("game_start", reason="event", time=0))
            assert "match has started" in (await call(client, "wait_for_update"))["tell_user"]
            await player.send(update("unit_idle", reason="event", time=1))
            assert "tell_user" not in await call(client, "wait_for_update")

    asyncio.run(scenario())


def test_the_start_of_the_match_comes_with_what_the_first_orders_need():
    async def scenario():
        async with match() as (_, player, client):
            opening = {"builders": [{"unit_id": 7}], "metal_spots": [[1, 2]]}
            await player.send(update("game_start", reason="event", opening=opening))
            await player.send(update("under_attack", reason="event", time=1))
            news = await call(client, "wait_for_update")
            assert news["opening"] == opening
            assert news["next_step"] == game_module.FIRST_ORDERS

            await player.send(seat(2, role="helper", instructions="Do as you are told."))
            await player.send(update("game_start", reason="event", opening=opening))
            news = await call(client, "wait_for_update")
            assert "match has started" in news["tell_user"]
            assert not {"opening", "next_step"} & set(news)

    asyncio.run(scenario())


def test_the_team_and_the_start_right_after_it_take_one_step(monkeypatch):
    async def scenario():
        async with match() as (_, player, client):
            waiting = asyncio.create_task(call(client, "wait_for_update"))
            await player.send(seat(2, starting=True))
            await asyncio.sleep(0.1)
            assert not waiting.done()
            await player.send(update("game_start", reason="event"))
            news = await waiting
            assert news["seat"] == told(2)
            assert news["events"] == [{"event": "game_start"}]

            monkeypatch.setattr(server_module, "START_SECONDS", 0.1)
            await player.send(seat(3, starting=True))
            assert await call(client, "wait_for_update") == {"reason": "seat", "seat": told(3)}

    asyncio.run(scenario())


def test_a_server_never_takes_the_port_that_the_game_will_listen_on():
    async def scenario():
        async with match() as (_, player, _):
            assert player.writer.get_extra_info("peername")[1] in game_module.LOCAL_PORTS
            assert 51235 not in game_module.LOCAL_PORTS

    asyncio.run(scenario())


def test_a_planned_opening_goes_to_every_match_that_starts():
    async def scenario():
        game = await FakeGame.start()
        steps = [{"name": "armmex", "count": 3}]
        async with server_for(game.port) as client:
            lobby = await game.join()
            await lobby.send(in_lobby("Picked.", team=2))
            await call(client, "wait_for_update")
            assert (await call(client, "plan_opening", steps=steps))["for"] == "the next match"
            await lobby.leave()

            for number in (1, 2):
                game.game_id = f"match {number}"
                player = await game.join()
                await player.send(seat(1, starting=True, role="ai"))
                request = await player.answer(ok=True, result={"steps": 1})
                assert (request["method"], request["params"]) == ("plan_opening", {"steps": steps})
                await player.send(update("game_start", reason="event", opening={"planned": {"done": 1}}))
                while "events" not in (news := await call(client, "wait_for_update")):
                    pass  # the news of a match without a team yet
                assert news["next_step"] == game_module.PLAN_RUNS
                # The same seat again, as after a reload, brings no second opening.
                await player.send(seat(1, starting=True, role="ai"))
                asked, _ = await asyncio.gather(player.answer(ok=True, result={}), call(client, "get_summary"))
                assert asked["method"] == "get_summary"
                await player.leave()

            game.game_id = "match 3"
            player = await game.join()
            await player.send(seat(1, starting=True, role="helper"))
            await call(client, "wait_for_update", timeout_seconds=0.05)
            asked, _ = await asyncio.gather(player.answer(ok=True, result={}), call(client, "get_summary"))
            assert asked["method"] == "get_summary", "a helper leaves the opening to the player"
        game.server.close()

    asyncio.run(scenario())


def test_a_long_wait_ends_before_the_client_cuts_it_off(monkeypatch):
    monkeypatch.setattr("bar_mcp.server.MAX_WAIT_SECONDS", 0.05)

    async def scenario():
        async with match() as (_, _, client):
            assert (await call(client, "wait_for_update", timeout_seconds=600))["timed_out"]

    asyncio.run(scenario())


def test_updates_merge_while_the_llm_is_busy():
    async def scenario():
        async with match() as (_, player, client):
            await player.send(update("unit_idle", reason="event", time=1, dropped=2))
            await player.send(update("unit_finished", "game_over", time=2, dropped=1))
            # The answer comes after the updates, so they have been read once it is here.
            await asyncio.gather(call(client, "get_map"), player.answer(ok=True, result={}))
            assert await call(client, "wait_for_update") == {
                "reason": "event",
                "summary": {"time": 2},
                "events": [{"event": "unit_idle"}, {"event": "unit_finished"}, {"event": "game_over"}],
                "dropped_events": 3,
                "your_calls": {"steps": 1, "waits_without_news": 0, "calls": {"get_map": 1, "wait_for_update": 1}},
                "next_step": server_module.KEEP_LESSONS + server_module.GAME_OVER,
            }
            assert (await call(client, "wait_for_update", timeout_seconds=0.05))["timed_out"]

    asyncio.run(scenario())


def test_the_oldest_waiting_events_go_first(monkeypatch):
    monkeypatch.setattr(game_module, "MAX_WAITING_EVENTS", 3)
    inbox = Inbox()
    inbox.add_update(update("a", "b", dropped=1))
    inbox.add_update(update("c", "d", "e"))
    taken = inbox.take()
    assert [event["event"] for event in taken["events"]] == ["c", "d", "e"]
    assert taken["dropped_events"] == 3


class Outbox:
    """Stands in for the stream to the client."""

    def __init__(self):
        self.sent = asyncio.Queue()

    async def send(self, item):
        await self.sent.put(item.message.params)

    async def next(self):
        return await asyncio.wait_for(self.sent.get(), 5)


def test_the_channel_waits_for_claude_to_go_quiet():
    async def scenario():
        outbox = Outbox()
        async with match(outbox=outbox, channel=True, quiet_seconds=0.3) as (_, player, client):
            await player.send(update("game_start", reason="event", time=1))
            first = await outbox.next()
            assert first["meta"] == {"reason": "event"}
            assert json.loads(first["content"]) == {
                "tell_user": game_module.MATCH_STARTED,
                "summary": {"time": 1},
                "events": [{"event": "game_start"}],
            }

            asked = asyncio.create_task(call(client, "get_summary"))
            request = await player.receive()
            await player.send(update("unit_idle", reason="event", time=2))
            await player.send(update("under_attack", time=3))
            await asyncio.sleep(0.6)
            assert outbox.sent.empty(), "a call is still running"
            await player.send({"type": "response", "id": request["id"], "ok": True, "result": {}})
            await asked
            assert outbox.sent.empty(), "the call only just ended"
            second = await outbox.next()
            events = json.loads(second["content"])["events"]
            assert [event["event"] for event in events] == ["unit_idle", "under_attack"]

    asyncio.run(scenario())


def test_two_llms_play_their_own_teams():
    async def scenario():
        game = await FakeGame.start()
        async with server_for(game.port) as red, server_for(game.port, name="blue") as blue:
            players = [await game.join(team_id=1), await game.join(team_id=2)]
            players.sort(key=lambda player: player.hello["name"], reverse=True)
            keys = [player.hello.pop("client_key") for player in players]
            assert keys[0] != keys[1]
            assert [player.hello for player in players] == [
                {"type": "hello", "protocol": 2, "name": "claude-code", "reports_activity": True},
                {"type": "hello", "protocol": 2, "name": "blue", "reports_activity": True},
            ]
            teams = [(await call(client, "wait_for_update"))["seat"]["team_id"] for client in (red, blue)]
            assert sorted(teams) == [1, 2]
            await players[0].send(update(time=10))
            await players[1].send(update(time=20))
            assert (await call(red, "wait_for_update"))["summary"] == {"time": 10}
            assert (await call(blue, "wait_for_update"))["summary"] == {"time": 20}
        game.server.close()

    asyncio.run(scenario())


def test_a_new_team_drops_the_old_ones_updates():
    async def scenario():
        async with match() as (_, player, client):
            await player.send(update("unit_idle", reason="event", time=1))
            await player.send(seat(2))
            await player.send(update("under_attack", reason="event", time=2))
            await asyncio.gather(client.call_tool("get_map", {}), player.answer(ok=True, result={}))
            await player.send(seat(3))
            await player.send(update("under_attack", reason="event", time=3))
            await asyncio.sleep(0.05)
            assert await call(client, "wait_for_update") == {
                "reason": "seat",
                "seat": told(3),
                "summary": {"time": 3},
                "events": [{"event": "under_attack"}],
            }

    asyncio.run(scenario())


def test_any_tool_tells_of_a_new_team_once():
    async def scenario():
        async with match() as (_, player, client):
            asked = asyncio.create_task(client.call_tool("get_summary", {}))
            request = await player.receive()
            await player.send(seat(2))
            await player.send({"type": "response", "id": request["id"], "ok": True, "result": {"team_id": 1}})
            result, news = (await asked).content
            assert json.loads(result.text) == {"team_id": 1}
            assert json.loads(news.text) == {"seat": told(2)}
            again, _ = await asyncio.gather(client.call_tool("get_map", {}), player.answer(ok=True, result={}))
            assert len(again.content) == 1

    asyncio.run(scenario())


def test_a_seat_carries_the_instructions():
    async def scenario():
        async with match() as (_, player, client):
            await player.send(seat(2) | {"role": "helper", "instructions": "Only scout."})
            told_seat = (await call(client, "wait_for_update"))["seat"]
            assert "help the user with their own player" in told_seat.pop("tell_user")
            assert told_seat == told(2) | {"role": "helper", "instructions": "Only scout."}

    asyncio.run(scenario())


def test_joining_with_a_code_takes_another_team():
    async def scenario():
        async with match() as (game, player, client):
            assert "code" in await call(client, "join", code="48")
            asked = asyncio.create_task(call(client, "join", code=" 4827"))
            assert await player.receive() is None
            again = await game.join(team_id=3)
            assert again.hello["client_key"] == "4827" and "previous" not in again.hello
            assert await asked == {"reason": "seat", "seat": told(3)}

    asyncio.run(scenario())


def test_losing_the_team():
    async def scenario():
        async with match() as (_, player, client):
            await player.send({"type": "seat", "reason": "The player took it."})
            assert await call(client, "wait_for_update") == {
                "reason": "seat",
                "seat": {"problem": "The player took it."},
            }
            assert "The player took it." in await call(client, "get_summary")
            assert "took it" in (await call(client, "wait_for_update", timeout_seconds=0.05))["problem"]
            await player.send(seat(1))
            assert (await call(client, "wait_for_update"))["seat"] == told(1)

    asyncio.run(scenario())


def test_a_client_that_never_had_a_team_waits_for_one():
    async def scenario():
        game = await FakeGame.start()
        async with server_for(game.port) as client:
            player = await game.join()
            result = await call(client, "wait_for_update", timeout_seconds=0.1)
            assert result["timed_out"] and "You have no team. Wait." in result["problem"]
            await player.send(seat(4))
            assert (await call(client, "wait_for_update"))["seat"] == told(4)
        game.server.close()

    asyncio.run(scenario())


def test_lessons_come_with_a_team_once_and_are_no_news():
    lessons, more = [{"id": 1, "text": "Scout."}], [{"id": 1, "text": "Scout."}, {"id": 2, "text": "Raid."}]

    async def scenario():
        game = await FakeGame.start()
        async with server_for(game.port) as client:
            player = await game.join()
            await player.send(in_lobby("Picked.", team=2) | {"lessons": lessons})
            assert (await call(client, "wait_for_update"))["seat"]["lessons"] == lessons
            await player.send(in_lobby("Picked.", team=2) | {"lessons": more})
            assert (await call(client, "wait_for_update", timeout_seconds=0.1))["timed_out"]
            await player.send(seat(1) | {"lessons": more})
            assert (await call(client, "wait_for_update"))["seat"]["lessons"] == more
            await player.send(seat(2, role="helper") | {"lessons": more})
            assert "lessons" not in (await call(client, "wait_for_update"))["seat"]
            await player.send(update("game_over"))
            over = await call(client, "wait_for_update")
            assert over["next_step"] == server_module.GAME_OVER, "a helper keeps lessons only when asked"

            # The match is over and its team gone, but not what it taught.
            await player.send(in_lobby("No team."))
            await call(client, "wait_for_update")
            asked, kept = await asyncio.gather(
                player.answer(ok=True, result={"saved": [3]}),
                call(client, "save_lessons", add=[{"text": "Expand.", "replaces": 2}]),
            )
            assert kept == {"saved": [3]}
            assert asked["params"] == {"add": [{"text": "Expand.", "replaces": 2}]}
        game.server.close()

    asyncio.run(scenario())


def in_lobby(reason, team=None, players=0):
    pick = team and {"role": "ai", "name": "red (1)", "team": team, "players": [{}] * players}
    return {"type": "seat", "reason": reason} | ({"lobby": pick} if pick else {})


def test_the_llm_hears_at_once_what_the_player_picks_in_the_lobby():
    async def scenario():
        game = await FakeGame.start()
        async with server_for(game.port) as client:
            player = await game.join()
            waiting = asyncio.create_task(call(client, "wait_for_update"))
            await player.send(in_lobby("Picked.", team=2, players=1))
            first = (await waiting)["seat"]
            assert "connected in the lobby" in first.pop("tell_user")
            assert first.pop("next_step") == game_module.PLAN_FIRST
            assert first == {"status": "Picked.", "lobby": in_lobby("", 2, 1)["lobby"]}
            assert await call(client, "get_summary") == "Picked."

            # Another player in the lobby is no news, and another team is.
            await player.send(in_lobby("Picked.", team=2, players=2))
            assert (await call(client, "wait_for_update", timeout_seconds=0.1))["timed_out"]
            await player.send(in_lobby("Moved.", team=1, players=2))
            moved = (await call(client, "wait_for_update"))["seat"]
            assert moved["lobby"]["team"] == 1 and "tell_user" not in moved
            await player.send(in_lobby("Removed."))
            assert "Removed." in (await call(client, "wait_for_update"))["seat"]["problem"]

            await player.send(in_lobby("Picked.", team=2))
            await call(client, "wait_for_update")
            await player.leave()
            result = await call(client, "wait_for_update", timeout_seconds=0.01)
            assert result["timed_out"] and "loading" in result["problem"]
            await game.join(team_id=3)
            assert (await call(client, "wait_for_update"))["seat"] == told(3)
        game.server.close()

    asyncio.run(scenario())


def test_reconnecting_to_the_same_match_keeps_the_seat():
    async def scenario():
        async with match() as (game, player, client):
            client_key = player.hello["client_key"]
            await player.send(update("unit_idle", reason="event"))
            await player.leave()
            player = await game.join(team_id=1)
            assert player.hello["previous"] == {"game_id": "match 1", "team_id": 1}
            assert player.hello["client_key"] == client_key
            await asyncio.sleep(0.05)
            waiting = await call(client, "wait_for_update")
            assert waiting["events"] == [{"event": "unit_idle"}]
            assert "seat" not in waiting

    asyncio.run(scenario())


def test_the_llm_waits_for_the_next_match_but_not_for_ever(monkeypatch):
    async def scenario():
        async with match() as (game, player, client):
            assert "next_step" not in await call(client, "wait_for_update", timeout_seconds=0.05)
            await player.send(update("game_over", reason="event"))
            assert (await call(client, "wait_for_update"))["next_step"] == server_module.KEEP_LESSONS + server_module.GAME_OVER
            await player.send(update("unit_idle", reason="event"))
            result = await call(client, "wait_for_update", timeout_seconds=0.1)
            assert result == {"timed_out": True, "next_step": server_module.NO_NEXT_MATCH_YET}

            await player.leave()
            game.game_id = "lobby"
            lobby = await game.join()
            await lobby.send(in_lobby("Picked.", team=2))
            seen = await call(client, "wait_for_update")
            while "lobby" not in seen["seat"]:
                seen = await call(client, "wait_for_update")
            with monkeypatch.context() as patch:
                patch.setattr(server_module, "NEXT_MATCH_SECONDS", 0)
                result = await call(client, "wait_for_update", timeout_seconds=0.05)
                assert result["next_step"] == server_module.NO_NEXT_MATCH
            result = await call(client, "wait_for_update", timeout_seconds=0.05)
            assert result["next_step"] == server_module.NO_NEXT_MATCH_YET

            await lobby.leave()
            game.game_id = "match 2"
            player = await game.join(team_id=1)
            assert (await call(client, "wait_for_update"))["seat"] == told(1)
            await player.send(update("game_start", reason="event"))
            assert "match has started" in (await call(client, "wait_for_update"))["tell_user"]
            assert "next_step" not in await call(client, "wait_for_update", timeout_seconds=0.05)

    asyncio.run(scenario())


def test_the_same_team_in_a_new_match_is_a_new_seat():
    async def scenario():
        async with match() as (game, player, client):
            await player.send(update("game_over", reason="event"))
            await player.leave()
            game.game_id = "match 2"
            await game.join(team_id=1)
            await asyncio.sleep(0.05)
            assert await call(client, "wait_for_update") == {"reason": "seat", "seat": told(1)}

    asyncio.run(scenario())


def test_calls_without_a_game_say_so():
    async def scenario():
        async with match() as (game, player, client):
            asked = asyncio.create_task(call(client, "get_summary"))
            await player.receive()
            game.server.close()
            await player.leave()
            assert "disconnected" in await asked
            assert "No game is connected" in await call(client, "get_summary")
            result = await call(client, "wait_for_update", timeout_seconds=0.05)
            assert "No game is connected" in result["problem"]

    asyncio.run(scenario())


def test_the_llm_reads_why_the_game_refused():
    async def scenario():
        game = await FakeGame.start()
        async with server_for(game.port) as client:
            player = await game.connection()
            await player.receive()
            await player.send({"type": "rejected", "reason": "this game speaks protocol 3, not 2"})
            assert await player.receive() is None
            assert "speaks protocol 3" in await call(client, "get_summary")
            await game.join(team_id=1)
            assert (await call(client, "wait_for_update"))["seat"] == told(1)
        game.server.close()

    asyncio.run(scenario())


def test_bad_lines_from_the_game():
    async def scenario():
        async with match() as (game, player, client):
            await player.send_line(b"not json")
            await player.send({"type": "new_thing"})
            await player.send(update(time=3))
            assert (await call(client, "wait_for_update"))["summary"] == {"time": 3}
            player.writer.write(b"x" * (2**20 + 100_000))
            await game.join(team_id=1)

    asyncio.run(scenario())


def test_the_channel_tells_of_a_new_team():
    async def scenario():
        outbox = Outbox()
        async with match(outbox=outbox, channel=True, quiet_seconds=0.05) as (_, player, _client):
            await player.send(seat(2))
            pushed = await outbox.next()
            assert pushed["meta"] == {"reason": "seat"}
            assert json.loads(pushed["content"]) == {"seat": told(2)}

    asyncio.run(scenario())


ORDER = {"unit_ids": [5], "command": "move", "x": 1, "z": 2}


async def give_and_wait(client, player, *results, **update_fields):
    """What the LLM gets for orders with `then_wait`, with an update that comes after them."""

    async def play():
        request = await player.answer(ok=True, result={"results": list(results)})
        await player.send(update("unit_idle", **update_fields))
        return request

    return await asyncio.gather(call(client, "give_orders", orders=[ORDER] * len(results), then_wait=True), play())


def test_orders_and_the_wait_after_them_take_one_call():
    async def scenario():
        async with match() as (_, player, client):
            result, request = await give_and_wait(client, player, {"ok": True, "units": 1}, time=3)
            assert request["params"] == {"orders": [ORDER]}
            assert result["done"] == 1 and result["update"]["summary"] == {"time": 3}

            failed = {"ok": False, "error": "Off the map"}
            result, _ = await give_and_wait(client, player, {"ok": True, "units": 1}, failed, time=4)
            assert result == {"done": 1, "others": [{"order": 2, **failed}]}
            assert (await call(client, "wait_for_update"))["changes"] == {"time": 4}

    asyncio.run(scenario())


def test_the_llm_hears_at_the_end_what_its_match_took():
    async def scenario():
        async with match() as (_, player, client):
            await call(client, "wait_for_update", timeout_seconds=0.01)
            await asyncio.gather(call(client, "get_map"), player.answer(ok=True, result={}))
            await player.send(update("game_over"))
            assert (await call(client, "wait_for_update"))["your_calls"] == {
                "steps": 1,
                "waits_without_news": 1,
                "calls": {"wait_for_update": 2, "get_map": 1},
            }

    asyncio.run(scenario())


def test_a_loaded_game_is_told_and_ends_old_news():
    async def scenario():
        async with match() as (game, player, client):
            await player.send(update("unit_idle", time=90))
            player.writer.close()
            loaded = {"id": "2026-12-31 10:00:00", "time": 52}
            for _ in range(2):  # told once, though the client connects again
                again = await game.join()
                await again.send(seat(1) | {"loaded": loaded})
                await asyncio.sleep(0.05)
                again.writer.close()
            news = await call(client, "wait_for_update", timeout_seconds=1)
            assert "from second 52" in news["seat"]["loaded"]
            assert "events" not in news

            again = await game.join()
            await again.send(seat(1) | {"loaded": loaded | {"id": "2026-12-31 10:05:00"}})
            news = await call(client, "wait_for_update", timeout_seconds=1)
            assert "loaded" in news["seat"]

    asyncio.run(scenario())


def test_any_result_brings_the_attacks_that_the_llm_has_not_read():
    async def scenario():
        async with match() as (_, player, client):
            attack = {"event": "under_attack", "time": 7, "x": 10, "z": 20, "count": 2, "names": ["armmex"]}
            await player.send(update("unit_idle", reason="event") | {"events": [{"event": "unit_idle"}, attack]})
            asked = asyncio.create_task(client.call_tool("get_map", {}))
            await player.answer(ok=True, result={})
            content = (await asked).content
            told = {"event": "under_attack", "time": 7, "x": 10, "z": 20, "units": ["armmex"], "hits": 2}
            assert json.loads(content[1].text) == {"attacks": [told]}
            assert await player.receive() == {"type": "attack_read", "time": 7}
            # The rest still waits, and the attack is not told again.
            assert (await call(client, "wait_for_update"))["events"] == [{"event": "unit_idle"}]

    asyncio.run(scenario())


def test_heavy_losses_do_not_wait_for_the_next_update():
    inbox = Inbox()
    losses = {"event": "heavy_losses", "time": 8, "group": "army", "x": 1, "z": 1, "lost": 0.25}
    inbox.add_update({"summary": {}, "events": [losses]})
    assert inbox.take_attacks() == [losses]


def test_an_update_of_attacks_alone_is_over_once_they_are_read():
    inbox = Inbox()
    inbox.add_update({"summary": {}, "events": [{"event": "under_attack", "x": 1, "z": 1, "names": ["armmex"]}]})
    assert len(inbox.take_attacks()) == 1
    assert inbox.take_attacks() == [] and inbox.take() is None
