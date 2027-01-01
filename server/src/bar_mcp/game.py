"""The game's side of the server: the connection to the mcp_bridge widget, the team it gives, and the updates it sends.

The protocol is described in modules/mcp_bridge/README.md.
"""

from __future__ import annotations

import asyncio
import json
import logging
import random
import secrets
import time
from dataclasses import asdict, dataclass, field, fields
from typing import Any

from bar_mcp.digest import digest_update, merge_events
from bar_mcp.tally import Tally

logger = logging.getLogger(__name__)

PROTOCOL = 2
HOST = "127.0.0.1"
DEFAULT_PORT = 51235
MAX_LINE = 1024 * 1024

RETRY_DELAY = 0.5  # a match starts a moment after it begins to listen
REJECTED_RETRY_DELAY = 10.0
WELCOME_TIMEOUT = 10.0
# The system takes the near end of a connection from a range that has the game's port in it. While no game listens, one of the
# many tries can then connect to itself, which keeps the port from the game for a minute. These lie outside that range.
LOCAL_PORTS = range(20000, 32000)
REQUEST_TIMEOUT = 30.0
# An LLM that stops listening must not grow this without end. The oldest go first, counted in `dropped_events`.
MAX_WAITING_EVENTS = 1000
# What the LLM hears of with the result of any call, because it may go on for long before it asks for an update.
ATTACKS = {"under_attack", "fight", "unit_destroyed", "commander_threatened", "heavy_losses", "outmatched"}

NO_GAME = (
    "No game is connected. The player has to start a game with no other human players in it, with an AI over MCP or "
    "Inactive AI on each team that an LLM should play. The MCP Listener widget has to be on in the widget list (F11), as it "
    "is by default."
)

LOADING = (
    "The player picked you for a team, and the match is loading, or they closed the lobby. You have no team until it has "
    "loaded."
)


LOADED = (
    "The player loaded a saved game, so the match goes on from second {time}. Forget what came after that. What you had set up "
    "by then goes on, but scripts began again from their start: see list_groups and list_scripts."
)

# Claude Desktop hides what Claude writes between two tool calls, and in a match Claude makes one call after another. Claude
# has a tool there whose messages are always shown.
SO_THAT_THEY_SEE = (
    "If you have a tool that sends the user a message, such as SendUserMessage, use that, side by side with your next calls. Load it if you "
    "have to. Text that you write between tool calls may be hidden from them, so only write it as text if you have no such tool."
)
# The chat shows the user nothing of an update, and an LLM left to itself starts playing without a word.
MATCH_STARTED = f"Tell the user now, in one sentence, that the match has started and that you are playing. {SO_THAT_THEY_SEE}"
MATCH_STARTED_HELPER = f"Tell the user now, in one sentence, that the match has started. {SO_THAT_THEY_SEE}"

FIRST_ORDERS = (
    "The match is running, and your builder stands idle until you order something. Unless your `instructions` say otherwise, "
    "give your first orders in this step, before you look anything up or plan further. Keep them short, for they take you time "
    "to write: extractors with one `build` and a `count` at the nearest of `metal_spots`, a little energy, then a factory "
    "with `then_produce`, all but the first with `queue: true`. What else you want to read, call side by side with that."
)

PLAN_RUNS = (
    "The orders of your planned opening are given: `planned` in `opening` has how many, and the `problems` of those that failed. "
    "Make up for these first, if there are any. Then read what you need side by side, and add to your builder's queue with "
    "`queue: true` before it runs out."
)
PLAN_FIRST = (
    "Unless your `instructions` say otherwise, plan your opening now with plan_opening and `then_wait: true`. The game then "
    "builds from the first moment of the match, while you still think."
)


class GameError(Exception):
    """A failure the LLM should read."""


def encode(message: dict[str, Any]) -> bytes:
    line = json.dumps(message, ensure_ascii=False, separators=(",", ":")).encode() + b"\n"
    if len(line) > MAX_LINE:
        raise GameError("The request is too large. Split it into smaller ones.")
    return line


@dataclass(frozen=True)
class Seat:
    """A team in one match."""

    game_id: Any
    map: Any
    team_id: int
    team_name: Any
    role: Any = None
    instructions: Any = None
    loaded: Any = None  # {"id", "time"} when the match comes from a saved game
    # Whether news of the start of the match may follow. The same team later is no other seat.
    starting: bool = field(default=False, compare=False)


def restore_seat(state: Any) -> Seat | None:
    if not isinstance(state, dict):
        return None
    return Seat(**{item.name: state.get(item.name) for item in fields(Seat)})


def to_tuple(value: Any) -> Any:
    """JSON has no tuples."""
    return tuple(map(to_tuple, value)) if isinstance(value, list) else value


class Inbox:
    """What the LLM has yet to read: which team it plays, if that changed, and the updates since, merged into one."""

    def __init__(self) -> None:
        self.seat: Seat | None = None
        self.no_seat_reason = "The game has not said which team is yours yet."
        self.lobby: dict[str, Any] | None = None
        self.over_since: float | None = None  # since the last match ended for the team, until it has one in another
        self.has_plan = False  # whether the LLM has planned its opening
        self._told_seat: Seat | None = None
        self._told_pick: dict[str, Any] | None = None
        self._told_place: tuple[Any, ...] | None = None
        self._lessons: Any = None  # from earlier matches
        self._told_lessons: Any = None
        self._update: dict[str, Any] | None = None
        self._known_summary: dict[str, Any] | None = None
        self._filled = asyncio.Event()
        self._updated = asyncio.Event()

    def clear(self) -> None:
        """Forget everything, as if the LLM had just come."""
        self.seat = self.lobby = self._told_seat = self._told_pick = self._told_place = self._update = self._known_summary = None
        self._lessons = self._told_lessons = None
        self.over_since = None
        self._note_filled()

    def export(self) -> dict[str, Any]:
        """All of it as JSON, for the server that takes over from this one."""
        return {
            "seat": self.seat and asdict(self.seat),
            "no_seat_reason": self.no_seat_reason,
            "lobby": self.lobby,
            "over_for": None if self.over_since is None else time.monotonic() - self.over_since,
            "has_plan": self.has_plan,
            "told_seat": self._told_seat and asdict(self._told_seat),
            "told_pick": self._told_pick,
            "told_place": self._told_place,
            "lessons": self._lessons,
            "told_lessons": self._told_lessons,
            "update": self._update,
            "known_summary": self._known_summary,
        }

    def restore(self, state: dict[str, Any]) -> None:
        """Go on from what `export` of another version gave."""
        self.seat = restore_seat(state.get("seat"))
        self.no_seat_reason = state.get("no_seat_reason") or self.no_seat_reason
        self.lobby = state.get("lobby")
        over_for = state.get("over_for")
        self.over_since = None if over_for is None else time.monotonic() - over_for
        self.has_plan = bool(state.get("has_plan"))
        self._told_seat = restore_seat(state.get("told_seat"))
        self._told_pick = state.get("told_pick")
        self._told_place = to_tuple(state.get("told_place"))
        self._lessons = state.get("lessons")
        self._told_lessons = state.get("told_lessons")
        self._update = state.get("update")
        self._known_summary = state.get("known_summary")
        self._note_filled()

    def set_seat(
        self, seat: Seat | None, reason: str = "", lobby: dict[str, Any] | None = None, lessons: Any = None
    ) -> None:
        """`lobby` is the team that the player picked for the LLM, before the match."""
        self.no_seat_reason = reason
        self._lessons = lessons
        self.lobby = lobby
        if seat is not None:
            self._told_pick = None
        if seat != self.seat:
            if seat is not None:
                self.over_since = None
            self.seat = seat
            self._update = None
            self._known_summary = None
        self._note_filled()

    def add_update(self, message: dict[str, Any]) -> None:
        if self.over_since is not None:
            return  # the player still looks at a match that is over, which is no reason to wake the LLM
        events = list(message.get("events") or [])
        if any(event.get("event") == "game_over" for event in events):
            self.over_since = time.monotonic()
        dropped = message.get("dropped_events") or 0
        reason = message.get("reason", "schedule")
        earlier_opening = None
        if self._update is not None:
            earlier_opening = self._update.get("opening")
            events = self._update["events"] + events
            dropped += self._update["dropped_events"]
            if self._update["reason"] == "event":
                reason = "event"
        excess = max(0, len(events) - MAX_WAITING_EVENTS)
        self._update = {
            "reason": reason,
            "summary": message.get("summary"),
            "events": events[excess:],
            "dropped_events": dropped + excess,
        }
        if opening := message.get("opening") or earlier_opening:
            self._update["opening"] = opening
        self._note_filled()

    async def wait(self) -> None:
        """Return once there is something to take."""
        await self._filled.wait()

    async def wait_for_start(self, seconds: float) -> None:
        """Return once there is an update, when all there is to take is a team in a match that is just starting.

        A match mostly starts right after its teams are given. The LLM would be busy with the news of its team just then.
        """
        if self.seat is None or not self.seat.starting or self.seat == self._told_seat:
            return
        try:
            async with asyncio.timeout(seconds):
                await self._updated.wait()
        except TimeoutError:
            pass

    def take(self) -> dict[str, Any] | None:
        news = self.take_seat() or {}
        if self._update is not None:
            # A seat outranks the reason of the update that comes with it.
            news = news | digest_update(self._update, self._known_summary) | news
            self._known_summary = self._update["summary"]
            if any(event.get("event") == "game_start" for event in news["events"]):
                is_helper = self.seat is not None and self.seat.role == "helper"
                news = {"tell_user": MATCH_STARTED_HELPER if is_helper else MATCH_STARTED} | news
                # A helper leaves the first orders to the user.
                if "opening" in self._update and self.seat is not None and not is_helper:
                    opening = self._update["opening"]
                    news |= {"opening": opening, "next_step": PLAN_RUNS if "planned" in opening else FIRST_ORDERS}
        self._update = None
        self._note_filled()
        return news or None

    def take_attacks(self) -> list[dict[str, Any]]:
        """The attacks that the LLM has yet to read of. The rest of the update keeps waiting."""
        if self._update is None or self._has_seat_news():
            return []
        attacks = [event for event in self._update["events"] if event.get("event") in ATTACKS]
        if attacks:
            self._update["events"] = [event for event in self._update["events"] if event.get("event") not in ATTACKS]
            if not self._update["events"] and not self._update["dropped_events"]:
                self._update = None
            self._note_filled()
        return merge_events(attacks)

    def take_seat(self) -> dict[str, Any] | None:
        """The present seat, if the LLM does not know it yet."""
        if not self._has_seat_news():
            return None
        self._told_seat = seat = self.seat
        self._told_pick = self._pick()
        self._note_filled()
        if self.lobby is not None:
            told = {"status": self.no_seat_reason, "lobby": self.lobby}
            place = self._announce("connected in the lobby", self.lobby.get("role"), self.lobby.get("name"))
            plan = {"next_step": PLAN_FIRST} if self.lobby.get("role") == "ai" and not self.has_plan else {}
            return {"reason": "seat", "seat": place | told | self._take_lessons() | plan}
        if seat is None:
            self._told_place = None
            return {"reason": "seat", "seat": {"problem": self.no_seat_reason}}
        told = {"team_id": seat.team_id, "team_name": seat.team_name, "map": seat.map}
        if isinstance(seat.loaded, dict):
            told["loaded"] = LOADED.format(time=seat.loaded.get("time"))
        if seat.instructions is not None:
            told |= {"role": seat.role, "instructions": seat.instructions}
            where = "connected in the match" if seat.loaded is None else "connected in the saved game that they loaded"
            told = self._announce(where, seat.role, seat.team_name, (seat.game_id, seat.loaded)) | told
        return {"reason": "seat", "seat": told | self._take_lessons()}

    def _take_lessons(self) -> dict[str, Any]:
        """The lessons, unless the LLM has read them as they are. They are no news by themselves."""
        if not self._lessons or self._lessons == self._told_lessons:
            return {}
        self._told_lessons = self._lessons
        return {"lessons": self._lessons}

    def _announce(self, where: str, role: Any, name: Any, game_id: Any = None) -> dict[str, str]:
        """What the user should hear when the LLM gets another place, since they cannot see it in the chat."""
        place = (where, role, name, game_id)
        if place == self._told_place:
            return {}
        self._told_place = place
        task = f"help the user with their own player, {name}" if role == "helper" else f"play the AI {name}"
        return {"tell_user": f"Tell the user now, in one sentence, that you are {where} and will {task}. {SO_THAT_THEY_SEE}"}

    def _pick(self) -> dict[str, Any] | None:
        # The other players come and go while the player sets up the match, which is no reason to wake the LLM.
        return self.lobby and {key: value for key, value in self.lobby.items() if key != "players"}

    def _has_seat_news(self) -> bool:
        return self.seat != self._told_seat or self._pick() != self._told_pick

    def _note_filled(self) -> None:
        if self._update is not None or self._has_seat_news():
            self._filled.set()
        else:
            self._filled.clear()
        if self._update is not None:
            self._updated.set()
        else:
            self._updated.clear()


class Game:
    """Keeps a connection to the game, and sends it requests."""

    def __init__(self, port: int = DEFAULT_PORT, *, client_key: str | None = None, own_team: bool = False, reports_activity: bool = True) -> None:
        self.port = port
        # Lets the player pick this session in the lobby, and the match recognise it.
        self.client_key = client_key or secrets.token_hex(8)
        self.own_team = own_team
        self.tally = Tally()  # of this match
        self._tallied_game: Any = None
        # Whether the game may take a long time without calls as a sign that the LLM has stopped.
        self.reports_activity = reports_activity
        self._calls_running = 0
        self.inbox = Inbox()
        self._problem: str | None = NO_GAME
        self._writer: asyncio.StreamWriter | None = None
        self._welcome: dict[str, Any] = {}
        self._previous: dict[str, Any] | None = None
        self._requests: dict[int, asyncio.Future[Any]] = {}
        self._retry = asyncio.Event()
        self._last_id = 0
        self._plan: dict[str, Any] | None = None
        self._planned_game: Any = None  # the match that has the plan already
        self._sending_plan: asyncio.Task[None] | None = None

    @property
    def in_match(self) -> bool:
        """Whether it plays a team right now."""
        return self._writer is not None and self.inbox.seat is not None and self.inbox.lobby is None

    def export(self) -> dict[str, Any]:
        """What a new server needs to go on in this one's place, as JSON."""
        return {
            "client_key": self.client_key,
            "own_team": self.own_team,
            "plan": self._plan,
            "planned_game": self._planned_game,
            "previous": self._previous,
            "tallied_game": self._tallied_game,
            "tally": self.tally.export(),
            "inbox": self.inbox.export(),
        }

    def restore(self, state: dict[str, Any]) -> None:
        """Go on from what `export` of another version gave. Call this before `play`."""
        self.client_key = state.get("client_key") or self.client_key
        self.own_team = bool(state.get("own_team"))
        self._plan = state.get("plan")
        self._planned_game = state.get("planned_game")
        self._previous = state.get("previous")
        self._tallied_game = state.get("tallied_game")
        self.tally.restore(state.get("tally") or {})
        self.inbox.restore(state.get("inbox") or {})

    @property
    def problem(self) -> str | None:
        """Why the LLM cannot play at present."""
        if self._problem == NO_GAME and self.inbox.lobby is not None:
            return LOADING
        if self._problem is not None:
            return self._problem
        if self.inbox.lobby is not None:
            return self.inbox.no_seat_reason
        if self.inbox.seat is None:
            return f"You have no team. {self.inbox.no_seat_reason}"
        return None

    async def play(self, name: str) -> None:
        """Connect as `name`, and again whenever the game goes away, until cancelled."""
        while True:
            delay = RETRY_DELAY
            try:
                if not await self._connect(name):
                    delay = REJECTED_RETRY_DELAY
            except (OSError, ValueError) as error:
                # ValueError is a line over the limit, after which the stream cannot be followed.
                logger.debug("No connection to the game: %s", error)
                self._problem = NO_GAME
            try:
                async with asyncio.timeout(delay):
                    await self._retry.wait()
            except TimeoutError:
                pass
            self._retry.clear()

    async def join_with(self, code: str) -> None:
        """Ask the game for the team that has this code, over a new connection."""
        self.client_key = code
        self._previous = None
        self._problem = NO_GAME
        self.inbox.clear()
        self._retry.set()
        if self._writer is not None:
            self._writer.close()

    async def plan_opening(self, plan: dict[str, Any]) -> dict[str, Any]:
        """Keep the opening for every match to come, the one that is just starting included."""
        self._plan = plan
        self._planned_game = None
        self.inbox.has_plan = True
        seat = self.inbox.seat
        if seat is None:
            return {"planned": len(plan["steps"]), "for": "the next match"}
        await self._send_plan()
        return {"planned": len(plan["steps"]), "for": "this match and the next ones"}

    async def _send_plan(self) -> None:
        self._planned_game = self._welcome.get("game_id")
        await self.request("plan_opening", self._plan or {})

    async def _send_kept_plan(self) -> None:
        try:
            await self._send_plan()
        except GameError as error:
            # The LLM then hears of the start without a plan, and gives its first orders itself.
            logger.warning("The game did not take the planned opening: %s", error)

    def begin_call(self) -> None:
        """The LLM calls a tool. The game shows the player when an LLM has stopped doing so."""
        self._calls_running += 1
        if self._calls_running == 1:
            self._report_activity()

    def end_call(self) -> None:
        self._calls_running -= 1
        if self._calls_running == 0:
            self._report_activity()

    def report_attacks_read(self, events: list[dict[str, Any]]) -> None:
        """So that the game's log tells how long the LLM took to hear of each."""
        for event in events:
            if event.get("event") == "under_attack" and "time" in event and self._writer is not None:
                self._writer.write(encode({"type": "attack_read", "time": event["time"]}))

    def _report_activity(self) -> None:
        if self._writer is not None and self.reports_activity:
            self._writer.write(encode({"type": "activity", "active": self._calls_running > 0}))

    async def request(self, method: str, params: dict[str, Any], *, needs_team: bool = True) -> Any:
        if self._writer is None or (needs_team and self.problem is not None):
            raise GameError(self.problem or NO_GAME)
        self._last_id += 1
        request_id = self._last_id
        line = encode({"type": "request", "id": request_id, "method": method, "params": params})
        answer = asyncio.get_running_loop().create_future()
        self._requests[request_id] = answer
        try:
            self._writer.write(line)
            async with asyncio.timeout(REQUEST_TIMEOUT):
                return await answer
        except TimeoutError:
            raise GameError(
                f"The game did not answer within {REQUEST_TIMEOUT:g} seconds. "
                "It may be loading or frozen, and may still carry out the request."
            ) from None
        finally:
            del self._requests[request_id]

    async def _connect(self, name: str) -> bool:
        """Stay connected as long as the game does. Returns whether it let us in."""
        local_port = random.choice([port for port in random.sample(LOCAL_PORTS, 2) if port != self.port])
        reader, writer = await asyncio.open_connection(HOST, self.port, limit=MAX_LINE, local_addr=(HOST, local_port))
        try:
            hello = {"type": "hello", "protocol": PROTOCOL, "name": name, "client_key": self.client_key}
            if self.reports_activity:
                hello["reports_activity"] = True
            if self.own_team:
                hello["own_team"] = True
            if self._previous is not None:
                hello["previous"] = self._previous
            writer.write(encode(hello))
            async with asyncio.timeout(WELCOME_TIMEOUT):
                answer = parse(await reader.readline()) or {}
            if self.client_key != hello["client_key"]:
                return True  # joined with a code meanwhile
            if answer.get("type") == "rejected":
                problem = f"The game refused the connection: {answer.get('reason')}"
                if problem != self._problem:
                    logger.warning("%s", problem)
                self._problem = problem
                return False
            if answer.get("type") != "welcome":
                self._problem = NO_GAME
                return True
            self._welcome = answer
            self._problem = None
            self._writer = writer
            if self._calls_running:
                self._report_activity()
            logger.info("Connected to %s on %s", answer.get("game"), answer.get("map"))
            try:
                await self._read(reader)
            finally:
                self._disconnect()
            return True
        finally:
            writer.close()

    async def _read(self, reader: asyncio.StreamReader) -> None:
        while line := await reader.readline():
            message = parse(line)
            if message is None:
                logger.warning("Ignoring a line that is not a JSON object")
            elif message.get("type") == "update":
                self.inbox.add_update(message)
            elif message.get("type") == "response":
                self._answer(message)
            elif message.get("type") == "seat":
                self._sit(message)
            else:
                logger.warning("Ignoring a message of type %r", message.get("type"))

    def _sit(self, message: dict[str, Any]) -> None:
        team_id = message.get("team_id")
        if team_id is None:
            reason = str(message.get("reason") or "The game gave no reason.")
            logger.info("No team: %s", reason)
            lobby = message.get("lobby")
            self.inbox.set_seat(None, reason, lobby if isinstance(lobby, dict) else None, message.get("lessons"))
            return
        game_id = self._welcome.get("game_id")
        logger.info("Playing team %s", team_id)
        if game_id != self._tallied_game:
            self._tallied_game = game_id
            self.tally = Tally()
        self._previous = {"game_id": game_id, "team_id": team_id}
        self.inbox.set_seat(
            Seat(
                game_id,
                self._welcome.get("map"),
                team_id,
                message.get("team_name"),
                message.get("role"),
                message.get("instructions"),
                message.get("loaded"),
                message.get("starting") is True,
            ),
            lessons=message.get("lessons"),
        )
        is_new = self._planned_game != game_id
        if self._plan and is_new and message.get("starting") is True and message.get("role") != "helper":
            self._sending_plan = asyncio.create_task(self._send_kept_plan())

    def _answer(self, message: dict[str, Any]) -> None:
        answer = self._requests.get(message.get("id"))
        if answer is None or answer.done():
            logger.warning("Ignoring an answer to request %r, which is not waiting", message.get("id"))
        elif message.get("ok"):
            answer.set_result(message.get("result"))
        else:
            answer.set_exception(GameError(str(message.get("error") or "The game gave no reason.")))

    def _disconnect(self) -> None:
        self._writer = None
        self._problem = NO_GAME
        for answer in self._requests.values():
            if not answer.done():
                answer.set_exception(GameError("The game disconnected before it answered."))
        logger.info("Game disconnected")


def parse_float(text: str) -> float | int:
    """The game's numbers are float32: 0.35 arrives as 0.34999999403954."""
    number = round(float(text), 2)
    return int(number) if number.is_integer() else number


def parse(line: bytes) -> dict[str, Any] | None:
    try:
        message = json.loads(line.decode(errors="replace"), parse_float=parse_float)
    except (ValueError, RecursionError):
        return None
    return message if isinstance(message, dict) else None
