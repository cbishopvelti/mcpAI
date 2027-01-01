"""What the LLM reads of an update and of the results of its orders."""

from bar_mcp.digest import (
    digest_order_results,
    digest_update,
    merge_events,
    needs_attention,
)
from bar_mcp.game import Inbox, Seat


def event(kind, x=100, z=100, time=5, **fields):
    return {"event": kind, "frame": time * 30, "time": time, "x": x, "z": z, **fields}


def resource(**fields):
    return {"current": 312.5, "storage": 1000, "income": 12.25, "expense": 20, "pull": 20} | fields


def read(summary, known=None, *events, dropped=0):
    update = {"reason": "event", "summary": summary, "events": list(events), "dropped_events": dropped}
    return digest_update(update, known)


def test_the_first_update_has_the_whole_summary():
    summary = {"time": 7, "wind": 3, "own_units": {"armcom": 1}}
    assert read(summary) == {"reason": "event", "summary": summary, "events": []}


def test_enemy_groups_come_when_they_change_and_as_none_when_they_are_gone():
    group = {"x": 6950, "z": 5300, "units": {"corthud": 13}, "metal": 1820, "heading": "E", "speed": 45}
    assert read({"enemy_groups": [group]}, {"enemy_groups": []})["changes"] == {"enemy_groups": [group]}
    assert read({"enemy_groups": []}, {"enemy_groups": [group]})["changes"] == {"enemy_groups": []}
    assert read({"enemy_groups": [group]}, {"enemy_groups": [group]})["changes"] == {}


def test_later_updates_have_only_what_changed():
    before = {"time": 7, "frame": 210, "paused": False, "own_units": {"armcom": 1, "armpw": 4}, "visible_enemies": []}
    now = before | {"time": 9, "frame": 270, "own_units": {"armcom": 1, "armck": 2}, "visible_enemies": {"corak": 1}}
    assert read(now, before)["changes"] == {
        "time": 9,
        "own_units": {"armck": 2, "armpw": 0},
        "visible_enemies": {"corak": 1},
    }
    assert read(now | {"visible_enemies": []}, now)["changes"] == {"time": 9, "visible_enemies": {"corak": 0}}


def test_resources_come_every_time_without_what_repeats():
    before = {"metal": resource(), "energy": resource()}
    now = {"metal": resource(), "energy": resource(storage=1500, expense=5.5)}
    assert read(now, before)["changes"] == {
        "metal": {"current": 312, "income": 12, "pull": 20},
        "energy": {"current": 312, "storage": 1500, "income": 12, "expense": 5.5, "pull": 20},
    }


def test_a_new_team_starts_with_a_whole_summary():
    inbox = Inbox()
    for team_id in (1, 2):
        inbox.set_seat(Seat("match", "Test", team_id, "Team"))
        for key in ("summary", "changes"):
            inbox.add_update({"summary": {"time": 1}, "events": []})
            assert key in inbox.take()


def test_events_of_one_type_merge_within_an_area():
    merged = merge_events(
        [
            event("enemy_spotted", name="corak", unit_id=1, count=2),
            event("enemy_destroyed", name="corak", unit_id=1, count=1),
            event("enemy_spotted", name="corak", unit_id=2, count=1, x=900, time=8),
            event("enemy_spotted", name="corgator", unit_id=3, count=1),
            event("enemy_spotted", name="corak", unit_id=4, count=1, x=1200),
        ]
    )
    place = {"time": 5, "x": 100, "z": 100}
    assert merged == [
        {"event": "enemy_spotted", **place, "units": {"corak": 3, "corgator": 1}},
        {"event": "enemy_destroyed", **place, "units": {"corak": 1}},
        {"event": "enemy_spotted", **place, "x": 1200, "units": {"corak": 1}},
    ]


def test_units_that_need_orders_keep_their_ids():
    merged = merge_events(
        event("unit_finished", name=name, unit_id=n) for n, name in enumerate(["armck", "armpw", "armck"])
    )
    assert merged[0]["units"] == {"armck": [0, 2], "armpw": [1]}


def test_a_unit_with_orders_by_now_is_not_reported_idle():
    idle = [event("unit_idle", name="armck", unit_id=n) for n in (1, 2)]
    summary = {"idle_builders": [2], "idle_factories": []}
    assert read(summary, None, *idle)["events"][0]["units"] == {"armck": [2]}


def test_an_army_without_orders_is_reported_with_its_ids():
    idle = [event("army_idle", name="armpw", unit_id=n) for n in (1, 2)]
    summary = {"idle_builders": [], "idle_factories": []}
    assert read(summary, None, *idle)["events"][0]["units"] == {"armpw": [1, 2]}


def test_attackers_are_grouped_by_type():
    def attacker(unit_id, name, x):
        return {"unit_id": unit_id, "name": name, "x": x, "z": 10}

    hits = [
        event(
            "under_attack", names=["armpw"], count=3, attackers=[attacker(1, "cordoom", 50), attacker(2, "corak", 10)]
        ),
        event(
            "under_attack",
            names=["armpw", "armck"],
            count=1,
            attackers=[attacker(2, "corak", 20), attacker(3, "corak", 40)],
        ),
        event("under_attack", names=["armck"], count=1, unknown_attacker=True),
    ]
    assert merge_events(hits) == [
        {
            "event": "under_attack",
            "time": 5,
            "x": 100,
            "z": 100,
            "units": ["armpw", "armck"],
            "hits": 5,
            "attackers": [attacker(1, "cordoom", 50), {"name": "corak", "count": 2, "x": 30, "z": 10}],
            "unknown_attacker": True,
        }
    ]


def test_unknown_attackers_merge_by_direction():
    def attack(unknown):
        return event("under_attack", names=["armck"], count=1, unknown_attacker=unknown)

    merged = merge_events([attack({"N": 300}), attack(True), attack({"N": 200, "E": 500})])
    assert merged[0]["unknown_attacker"] == {"N": 300, "E": 500}


def test_other_events_pass_through():
    events = [
        {"event": "game_over", "time": 9, "won": True},
        {"event": "standing_order_fired", "x": 1, "z": 2, "group": "a"},
    ]
    assert merge_events(events) == events


def test_orders_that_worked_are_only_counted():
    orders = [{"unit_ids": [1, 2]}, {"unit_ids": [3]}, {"unit_ids": [4, 5]}, {"group": "a"}]
    fine = {"ok": True, "units": 2}
    partly = {"ok": True, "units": 1, "skipped": [5]}
    failed = {"ok": False, "error": "No such unit"}
    assert digest_order_results({"results": [fine, failed, partly, fine]}, orders) == {
        "done": 2,
        "others": [{"order": 2, **failed}, {"order": 3, **partly}],
    }
    assert digest_order_results({"results": [fine]}, orders[:1]) == {"done": 1}


def test_an_order_tells_where_buildings_go_only_if_that_is_news():
    orders = [{"unit_ids": [1], "command": "build", "x": 100, "z": 200, **more} for more in ({}, {}, {"count": 2})]
    results = [{"ok": True, "units": 1, "places": places} for places in ([[112, 208]], [[400, 200]], [[96, 200], [160, 200]])]
    assert digest_order_results({"results": results}, orders) == {
        "done": 3,
        "places": {"2": [[400, 200]], "3": [[96, 200], [160, 200]]},
    }


def test_an_unfinished_building_needs_attention_and_a_dead_unit_does_not() -> None:
    orders = [{"unit_ids": [1, 2], "command": "stop"}]
    site = {"unit_id": 30, "name": "armsolar", "build_progress": 0.6}
    left = digest_order_results({"results": [{"ok": True, "units": 2, "abandoned": [site]}]}, orders)
    assert left == {"done": 0, "others": [{"order": 1, "ok": True, "units": 2, "abandoned": [site]}]}
    assert needs_attention(left)
    assert needs_attention(digest_order_results({"results": [{"ok": True, "units": 2, "kept_back": [1]}]}, orders))
    detour = {"length": 5000, "direct": 1000}
    for route, is_urgent in [(detour, False), (detour | {"enemies": {"corllt": 2}}, True), (detour | {"stops_at": [1, 2]}, True)]:
        warned = digest_order_results({"results": [{"ok": True, "units": 2, "route": route}]}, orders)
        assert warned["others"][0]["route"] == route
        assert needs_attention(warned) is is_urgent
    assert not needs_attention(digest_order_results({"results": [{"ok": True, "units": 1, "skipped": [2]}]}, orders))


def test_sums_of_one_fight_add_up():
    def fight(**fields):
        return event("fight", frame=1, **fields)

    merged = merge_events(
        [
            fight(since=3, metal_lost=50, metal_killed=0, lost={"armpw": 1}, unknown_attacker={"N plasma": 300}, advantage=2),
            fight(since=1, metal_lost=9, metal_killed=5, x=9000),
            fight(time=9, since=6, metal_lost=80, metal_killed=40, lost={"armpw": 1, "armck": 1}, killed={"corak": 1}, x=300),
        ]
    )
    assert merged == [
        {
            "event": "fight",
            "time": 9,
            "since": 3,
            "x": 300,
            "z": 100,
            "metal_lost": 130,
            "metal_killed": 40,
            "lost": {"armpw": 2, "armck": 1},
            "killed": {"corak": 1},
            "unknown_attacker": {"N plasma": 300},
        },
        {"event": "fight", "time": 5, "since": 1, "x": 9000, "z": 100, "metal_lost": 9, "metal_killed": 5},
    ]


def test_paused_factories_are_said_each_time():
    paused = {"paused_factories": [7], "idle_factories": [8]}
    assert read(paused, paused)["changes"] == {"paused_factories": [7]}
    assert read({"paused_factories": []}, paused)["changes"] == {"paused_factories": []}
    assert read({"paused_factories": []}, {"paused_factories": []})["changes"] == {}
