"""Plays the widget's part of the protocol."""

import asyncio
import json
import socket


def free_port():
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


def update(*events, reason="schedule", time=0, dropped=0, **more):
    return {
        "type": "update",
        "reason": reason,
        "summary": {"time": time},
        "events": [{"event": event} for event in events],
        "dropped_events": dropped,
    } | more


def seat(team_id, **more):
    return {"type": "seat", "team_id": team_id, "team_name": f"Team {team_id}"} | more


def told(team_id):
    """What the LLM reads about `seat(team_id)`."""
    return {"team_id": team_id, "team_name": f"Team {team_id}", "map": "Test"}


class FakeGame:
    """Listens, and hands out the servers that connect in the order they come."""

    def __init__(self, game_id):
        self.game_id = game_id
        self.players = asyncio.Queue()
        self.server = None

    @classmethod
    async def start(cls, port=0, game_id="match 1"):
        game = cls(game_id)
        game.server = await asyncio.start_server(
            lambda reader, writer: game.players.put_nowait(Player(reader, writer)), "127.0.0.1", port, limit=2**21
        )
        return game

    @property
    def port(self):
        return self.server.sockets[0].getsockname()[1]

    async def connection(self):
        """The next server to connect, before anything is said."""
        return await asyncio.wait_for(self.players.get(), 10)

    async def join(self, team_id=None):
        """Welcome the next server, and give it a team."""
        player = await self.connection()
        player.hello = await player.receive()
        await player.send(
            {"type": "welcome", "protocol": 2, "game_id": self.game_id, "game": "Beyond All Reason", "map": "Test"}
        )
        await player.send({"type": "seat", "reason": "Wait."} if team_id is None else seat(team_id))
        return player


class Player:
    """The game's end of the connection to one server."""

    def __init__(self, reader, writer):
        self.reader = reader
        self.writer = writer
        self.hello = None
        self.activity = []

    async def send(self, message):
        await self.send_line(json.dumps(message).encode())

    async def send_line(self, line):
        self.writer.write(line + b"\n")
        await self.writer.drain()

    async def receive(self):
        """The next message, or None once the server has closed the connection. `activity` keeps those about calls."""
        while line := await asyncio.wait_for(self.reader.readline(), 5):
            message = json.loads(line)
            if message["type"] != "activity":
                return message
            self.activity.append(message["active"])
        return None

    async def answer(self, **answer):
        """Answer the next request, and return it."""
        request = await self.receive()
        await self.send({"type": "response", "id": request["id"], **answer})
        return request

    async def leave(self):
        self.writer.close()
