"""One server for many chats, as Claude Desktop runs it: every chat joins as a player of its own.

Nothing in a tool call tells which chat it came from, so each chat gets a name to pass along.
"""

from __future__ import annotations

import asyncio
import hashlib
import time
from dataclasses import dataclass, field
from typing import Annotated, Any

from mcp import types
from pydantic import Field

from bar_mcp.game import Game, GameError
from bar_mcp.server import (
    INSTRUCTIONS,
    THEN_WAIT_INSTRUCTIONS,
    WAIT_INSTRUCTIONS,
    BridgeServer,
    unwrap,
)
from bar_mcp.tools import (
    CALL_TOOL,
    JOIN,
    METHODS,
    WAIT_FOR_UPDATE,
    CallTool,
    Code,
    Params,
    WaitForUpdate,
    describe,
)

# A chat does not say when it is over. Its player would take a team in every later match.
IDLE_SECONDS = 30 * 60.0
# One with a code takes no other team, and may have nothing to do until the user asks for something.
CODE_IDLE_SECONDS = 6 * 60 * 60.0
# With several chats, or in the lobby where another may be about to join. Shorter, because Claude Desktop may hold back
# the calls of other chats meanwhile. Not too short, because each wait that ends without news costs the LLM a step.
SHARED_WAIT_SECONDS = 30.0
# After a match the chat is long, so a step costs more, and it has joined already.
BETWEEN_MATCHES_WAIT_SECONDS = 60.0

CHAT_INSTRUCTIONS = (
    """\
Every chat is a player of its own, and never more than one. Call join once in this chat, before any other tool, and pass \
the `player` it returns to all of them. The lobby shows the user a code for each team. Pass it to join, and that team is yours. \
Without a code, ask the user for one. Then do what `tell_user` in its result says, and as the \
`instructions` there say. If it has a `problem`, tell the user. You only hear of the game while \
you wait in wait_for_update, and with the result of any other tool.

"""
    + INSTRUCTIONS.format(updates=WAIT_INSTRUCTIONS, then_wait=THEN_WAIT_INSTRUCTIONS)
)
# Every tool has it, so `join` alone explains it.
PLAYER = {"type": "string"}


class Join(Params):
    """Enter the game as a player of your own. Call this once in every chat, before the other tools.

    Returns your `player`, which every other tool needs. Use only the one from this chat; others belong to other chats.
    A chat is one player at most. First tell the user what came of it, as `tell_user` in the result says. Then follow the
    `instructions` there.
    """

    name: Annotated[
        str,
        Field(min_length=1, max_length=40, description="What the user sees in the game. A name they gave you, or your own"),
    ]
    code: Annotated[
        Code | None,
        Field(description="The code that the user gave you in this chat, from the lobby or the match. It decides your team. Never reuse one from another chat"),
    ] = None
    help_user: Annotated[
        bool,
        Field(description="Only without a code: true to command the user's own team together with them, if they ask for that"),
    ] = False
    replaces: Annotated[
        str | None,
        Field(description="The `player` that you already are in this chat, if you joined before. It leaves the game"),
    ] = None


class Leave(Params):
    """Leave the game when the user is done with you. Your team stands idle until another player takes it."""


@dataclass
class ChatPlayer:
    game: Game
    code: str | None
    connection: asyncio.Task[None]
    last_call: float = field(default_factory=time.monotonic)
    calls_running: int = 0


class ChatServer(BridgeServer):
    """The tools work while `play` runs."""

    def __init__(self, port: int) -> None:
        super().__init__(Game(port), instructions=CHAT_INSTRUCTIONS)
        self._port = port
        self._tools = METHODS | {WAIT_FOR_UPDATE: WaitForUpdate, "leave": Leave, CALL_TOOL: CallTool}
        self._players: dict[str, ChatPlayer] = {}
        self._outdated: set[str] = set()

    async def play(self) -> None:
        """Send off the players of chats that have gone silent, and all of them once cancelled."""
        try:
            while True:
                await asyncio.sleep(min(IDLE_SECONDS, 60))
                for name, player in list(self._players.items()):
                    limit = CODE_IDLE_SECONDS if player.code else IDLE_SECONDS
                    if not player.calls_running and time.monotonic() - player.last_call >= limit:
                        await self._remove(name)
        finally:
            for name in list(self._players):
                await self._remove(name)

    def _games(self) -> list[Game]:
        return [player.game for player in self._players.values()]

    def _export(self) -> dict[str, Any]:
        players = [
            {"name": name, "code": player.code, "silent_for": time.monotonic() - player.last_call, "game": player.game.export()}
            for name, player in self._players.items()
        ]
        return {"players": players, "outdated": list(self._outdated)}

    def _restore(self, state: dict[str, Any]) -> None:
        self._outdated.update(state.get("outdated") or [])
        for player in state.get("players") or []:
            game = Game(self._port)
            game.restore(player.get("game") or {})
            self._add(player["name"], game, player.get("code")).last_call -= player.get("silent_for") or 0

    def _add(self, name: str, game: Game, code: str | None) -> ChatPlayer:
        player = self._players[name] = ChatPlayer(game, code, asyncio.create_task(game.play(name)))
        return player

    def _tells_changes(self, game: Game) -> bool:
        # A chat that is just joining hears it with its next call.
        return game is not self.game and super()._tells_changes(game)

    def _choose_wait(self, game: Game) -> float:
        if len(self._players) == 1 and game.inbox.seat is not None:
            return super()._choose_wait(game)
        if len(self._players) == 1 and game.inbox.over_since is not None:
            return BETWEEN_MATCHES_WAIT_SECONDS
        return SHARED_WAIT_SECONDS

    def _describe_tools(self) -> list[types.Tool]:
        tools = [describe(JOIN, Join)]
        for name, model in self._tools.items():
            tool = describe(name, model)
            schema = tool.input_schema
            schema["properties"] = {"player": PLAYER} | schema.get("properties", {})
            schema["required"] = ["player", *schema.get("required", [])]
            tools.append(tool)
        return tools

    async def _call_tool(self, ctx: Any, params: types.CallToolRequestParams) -> types.CallToolResult:
        tool, arguments = unwrap(params)
        if tool == JOIN:
            return await self._respond(self.game, self._join(arguments))
        name = arguments.pop("player", None)
        player = self._players.get(name) if isinstance(name, str) else None
        if player is None:
            return await self._respond(self.game, self._refuse(name))
        player.calls_running += 1
        try:
            if tool == "leave":
                return await self._respond(self.game, self._leave(name))
            return await self._respond(player.game, self._run_tool(player.game, tool, arguments))
        finally:
            player.calls_running -= 1
            player.last_call = time.monotonic()

    async def _join(self, arguments: dict[str, Any]) -> dict[str, Any]:
        wanted = Join.model_validate(arguments)
        if wanted.replaces in self._players:
            await self._remove(wanted.replaces)
        # A code is for one player. This is the same chat again, or one that the user moved the team to.
        for other, player in list(self._players.items()):
            if wanted.code and player.code == wanted.code:
                await self._remove(other)
                self._outdated.add(other)
        name, number = wanted.name, 1
        # Not the name of one that lost its code, whose chat may still use it.
        while name in self._players or name in self._outdated:
            number += 1
            name = f"{wanted.name} {number}"
        # Made from the name, so that a team picked in the lobby is still this chat's after Claude Desktop restarts.
        key = wanted.code or hashlib.sha256(name.encode()).hexdigest()[:16]
        game = Game(self._port, client_key=key, own_team=wanted.help_user)
        self._add(name, game, wanted.code)
        return {"player": name} | await self._wait_for_seat(game)

    async def _leave(self, name: str) -> dict[str, Any]:
        await self._remove(name)
        return {"left": True}

    async def _refuse(self, name: Any) -> None:
        if name is None:
            raise GameError("Pass your `player`. If you have none in this chat, call join first.")
        if name in self._outdated:
            raise GameError(
                f"The code of {name!r} was used to join again, so that player has left. If you joined twice in this chat, "
                "use the `player` from the last time. Else another chat has your team: tell the user, and do not join "
                "unless they give you a new code."
            )
        raise GameError(f"There is no player {name!r} any more. Call join again, with the same name and code.")

    async def _remove(self, name: str) -> None:
        connection = self._players.pop(name).connection
        connection.cancel()
        await asyncio.gather(connection, return_exceptions=True)
