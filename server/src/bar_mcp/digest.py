"""Shortens what the LLM reads, because everything it has read is read again with each of its later steps."""

from __future__ import annotations

from collections.abc import Iterable
from typing import Any

# Events of one type this close to the first of them become one.
MERGE_RADIUS = 1000  # elmos

# How the units in a merged event are given. Orders need the IDs of these.
UNIT_COUNTS = {"unit_destroyed", "enemy_spotted", "enemy_destroyed"}
UNIT_IDS = {"unit_finished", "unit_idle", "army_idle"}
UNIT_NAMES = {"under_attack"}
FIGHT = "fight"

# The same all match long, or of no use to an LLM that did not ask.
ONLY_AT_FIRST = {"frame", "wind"}
UNIT_TOTALS = ("own_units", "visible_enemies", "remembered_enemies")
RESOURCES = ("metal", "energy")
IDLE_UNITS = ("idle_builders", "idle_factories")
# Easily forgotten, so said each time as long as there are any.
REMINDERS = {"paused_factories"}


def digest_update(update: dict[str, Any], known: dict[str, Any] | None) -> dict[str, Any]:
    """The update as the LLM reads it. `known` is the summary of the last one that it read."""
    summary = update["summary"]
    if known is None or not isinstance(summary, dict):
        result = {"reason": update["reason"], "summary": summary}
    else:
        result = {"reason": update["reason"], "changes": find_changes(summary, known)}
    result["events"] = merge_events(drop_busy(update["events"], summary))
    if update["dropped_events"]:
        result["dropped_events"] = update["dropped_events"]
    return result


def find_changes(summary: dict[str, Any], known: dict[str, Any]) -> dict[str, Any]:
    changes: dict[str, Any] = {}
    for key, value in summary.items():
        if key in ONLY_AT_FIRST:
            continue
        before = known.get(key)
        if key in UNIT_TOTALS:
            # The game writes an empty object as [].
            now, then = dict(value or {}), dict(before or {})
            counts = {name: now.get(name, 0) for name in now | then if now.get(name) != then.get(name)}
            if counts:
                changes[key] = counts
        elif key in RESOURCES and isinstance(value, dict) and isinstance(before, dict):
            changes[key] = shorten_resource(value, before)
        elif key == "time" or value != before or (key in REMINDERS and value):
            changes[key] = value
    return changes


def shorten_resource(resource: dict[str, Any], before: dict[str, Any]) -> dict[str, Any]:
    """Without a `storage` that is the same as before, and without an `expense` that covers the whole `pull`."""
    short = {}
    for field, value in resource.items():
        same_storage = field == "storage" and value == before.get(field)
        full_expense = field == "expense" and value == resource.get("pull")
        if not same_storage and not full_expense:
            short[field] = round(value) if abs(value) >= 10 else value
    return short


def drop_busy(events: list[dict[str, Any]], summary: Any) -> list[dict[str, Any]]:
    """Without the units that were idle when their event came, and have orders by now."""
    if not isinstance(summary, dict) or not any(key in summary for key in IDLE_UNITS):
        return events
    idle = {unit_id for key in IDLE_UNITS for unit_id in summary.get(key) or []}
    return [event for event in events if event.get("event") != "unit_idle" or event.get("unit_id") in idle]


def merge_events(events: Iterable[dict[str, Any]]) -> list[dict[str, Any]]:
    """One event for each type and area, at the place and time of the first."""
    merged: list[dict[str, Any]] = []
    for event in events:
        event = {key: value for key, value in event.items() if key != "frame"}
        kind = event.get("event")
        if kind == FIGHT and (fight := next((other for other in merged if goes_on(other, event)), None)):
            add_fight(fight, event)
            continue
        if kind not in UNIT_COUNTS | UNIT_IDS | UNIT_NAMES or not is_placed(event):
            merged.append(event)
            continue
        entry = next(
            (other for other in merged if other["event"] == kind and "units" in other and near(other, event)), None
        )
        if entry is None:
            entry = {key: event[key] for key in ("event", "time", "x", "z") if key in event}
            entry["units"] = [] if kind in UNIT_NAMES else {}
            merged.append(entry)
        add_event(entry, event)
    for entry in merged:
        if "units" in entry and "attackers" in entry:
            entry["attackers"] = group_attackers(entry["attackers"])
    return merged


def is_placed(event: dict[str, Any]) -> bool:
    return isinstance(event.get("x"), (int, float)) and isinstance(event.get("z"), (int, float))


def near(a: dict[str, Any], b: dict[str, Any]) -> bool:
    return (a["x"] - b["x"]) ** 2 + (a["z"] - b["z"]) ** 2 <= MERGE_RADIUS**2


def goes_on(earlier: dict[str, Any], event: dict[str, Any]) -> bool:
    return earlier.get("event") == FIGHT and is_placed(earlier) and is_placed(event) and near(earlier, event)


def add_fight(fight: dict[str, Any], event: dict[str, Any]) -> None:
    """The sum of what was lost and killed, and all else as it stands in the later one."""
    earlier = dict(fight)
    fight.clear()
    fight |= event
    fight["since"] = min(earlier["since"], event["since"])
    for key in ("metal_lost", "metal_killed"):
        fight[key] = earlier[key] + event[key]
    for key in ("lost", "killed"):
        if earlier.get(key):
            counts = event.get(key, {})
            fight[key] = {name: earlier[key].get(name, 0) + counts.get(name, 0) for name in earlier[key] | counts}
    if unknown := earlier.get("unknown_attacker"):
        fight["unknown_attacker"] = merge_unknown(unknown, event.get("unknown_attacker"))


def add_event(entry: dict[str, Any], event: dict[str, Any]) -> None:
    kind, units = entry["event"], entry["units"]
    name, count = event.get("name", "unknown"), event.get("count", 1)
    if kind in UNIT_NAMES:
        units.extend(name for name in event.get("names", [name]) if name not in units)
        entry["hits"] = entry.get("hits", 0) + count
    elif kind in UNIT_IDS:
        units.setdefault(name, []).append(event.get("unit_id"))
    else:
        units[name] = units.get(name, 0) + count
    if attackers := event.get("attackers"):
        entry.setdefault("attackers", []).extend(attackers)
    if unknown := event.get("unknown_attacker"):
        entry["unknown_attacker"] = merge_unknown(entry.get("unknown_attacker"), unknown)


def merge_unknown(before: Any, unknown: Any) -> Any:
    """The least range by direction and weapon, the longest where there are several. True when no direction is known."""
    ranges = dict(before) if isinstance(before, dict) else {}
    if isinstance(unknown, dict):
        for direction, least in unknown.items():
            ranges[direction] = max(least, ranges.get(direction, 0))
    return ranges or True


def group_attackers(attackers: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """One row for each type of unit: a single one with its ID and last place, more with their number and centre."""
    latest = {attacker["unit_id"]: attacker for attacker in attackers}
    by_name: dict[str, list[dict[str, Any]]] = {}
    for attacker in latest.values():
        by_name.setdefault(attacker["name"], []).append(attacker)
    return [
        group[0]
        if len(group) == 1
        else {
            "name": name,
            "count": len(group),
            "x": round(sum(attacker["x"] for attacker in group) / len(group)),
            "z": round(sum(attacker["z"] for attacker in group) / len(group)),
        }
        for name, group in by_name.items()
    ]


# A building this near to where the LLM wanted it is there, as far as the LLM cares.
SAME_PLACE = 32  # elmos


def digest_order_results(result: Any, orders: list[dict[str, Any]]) -> Any:
    """Counts the orders that all their units carry out, and lists the others with their position in the call.

    `places` has where buildings go, for the orders whose buildings go elsewhere than they asked.
    """
    results = result.get("results") if isinstance(result, dict) else None
    if not isinstance(results, list) or len(results) != len(orders):
        return result
    others, places = [], {}
    for number, (order, outcome) in enumerate(zip(orders, results, strict=True), 1):
        outcome = dict(outcome)
        built = outcome.pop("places", None)
        if built and not is_as_asked(order, built):
            places[str(number)] = built
        units = len(set(order["unit_ids"])) if "unit_ids" in order else outcome.get("units")
        if outcome != {"ok": True, "units": units}:
            others.append({"order": number} | outcome)
    digest = {key: value for key, value in result.items() if key != "results"} | {"done": len(results) - len(others)}
    return digest | ({"places": places} if places else {}) | ({"others": others} if others else {})


def is_as_asked(order: dict[str, Any], places: list[list[float]]) -> bool:
    x, z = places[0]
    return (
        order.get("count", 1) == 1 and abs(x - order["x"]) <= SAME_PLACE and abs(z - order["z"]) <= SAME_PLACE
    )


def needs_attention(digest: Any) -> bool:
    """Whether the LLM should look at the result of its orders before it waits: one failed, or will not go as meant."""
    others = digest.get("others", []) if isinstance(digest, dict) else []
    return any(
        other.get("ok") is False
        or "abandoned" in other
        or "kept_back" in other
        # a detour alone can wait
        or not {"enemies", "stops_at"}.isdisjoint(other.get("route", {}))
        for other in others
    )
