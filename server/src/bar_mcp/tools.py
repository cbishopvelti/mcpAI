"""The bridge's methods as MCP tools: one model per method, holding its parameters.

The parameters are described in modules/mcp_bridge/README.md. The widget applies the defaults and checks the values
against the game; the models give the LLM a schema and catch mistakes that need no game to find.
"""

from __future__ import annotations

import inspect
from typing import Annotated, Any, Literal

from mcp.types import Tool, ToolAnnotations
from pydantic import BaseModel, BeforeValidator, ConfigDict, Field

# Claude Desktop cut a longer call off, and the update was lost with it.
MAX_WAIT_SECONDS = 120

EventName = Literal[
    "game_start",
    "game_over",
    "unit_finished",
    "unit_destroyed",
    "unit_idle",
    "army_idle",
    "factory_blocked",
    "under_attack",
    "commander_threatened",
    "fell_back",
    "heavy_losses",
    "outmatched",
    "enemy_spotted",
    "enemy_destroyed",
    "resource_low",
    "resource_full",
    "metal_piling_up",
    "standing_order_fired",
    "standing_order_ended",
    "group_empty",
    "script_message",
    "script_failed",
    "script_ended",
    "missile_ready",
    "missile_launched",
    "missile_result",
    "enemy_nuke_launched",
    "enemy_nuke_result",
]
StandingOrder = Literal[
    "retreat",
    "withdraw",
    "evade",
    "attack_when_gathered",
    "defend",
    "scout",
    "avoid_guns",
    "stay_within",
    "balance_economy",
    "rebuild",
    "claim_metal",
    "reclaim",
]

X = Annotated[float, Field(description="Elmos from the west edge")]
Z = Annotated[float, Field(description="Elmos from the north edge")]
Radius = Annotated[float, Field(gt=0, description="Elmos")]
UnitName = Annotated[str, Field(description="Internal unit name, such as armcom in Beyond All Reason or factorycloak in Zero-K")]
Code = Annotated[
    str,
    BeforeValidator(lambda code: str(code).strip() if isinstance(code, str | int) else code),
    Field(pattern="^[0-9]{4}$"),
]
Facing = Annotated[int, Field(ge=0, le=3, description="0 south, 1 east, 2 north, 3 west. Default 0")]


class Params(BaseModel):
    """The docstring of a subclass is the description of its tool."""

    model_config = ConfigDict(extra="forbid")


class ActingParams(Params):
    """Parameters of a tool after which the LLM mostly has nothing to do but wait."""

    then_wait: Annotated[
        bool | None,
        Field(description="true: then wait as wait_for_update does, and return the update too. Saves that call"),
    ] = None


class GetSummary(Params):
    """The state of your team: resources, unit counts by name, idle builders and factories, visible enemies.

    `metal` and `energy` have `income`, `expense` and `pull` per second; `pull` over `income` with little in
    `current` means construction is stalling. `demand` has what wants most of them at full speed, for each type that is
    built (`builds`, with the `builders`) or that `runs`: when short, give the least urgent low `priority`. `enemy_groups` has the 8 strongest armies in sight or on radar: `units`,
    `metal`, what those you know cost, and `heading` and `speed` (elmos per second) of one that moves. `unknown` is a
    moving dot on radar. `remembered_armies` has those that you saw in the last 5 minutes and have lost: where they were
    at `last_seen`, in game seconds like `time`. They are likely still around.
    `lost_extractors` has the `[x, z]` of extractors that you lost and no builder is on its way to:
    put those that are `free` up again, and drive the enemy from the others first.
    `paused_factories` start nothing more until you order `wait` with `enabled: false`.
    """


class GetGuide(Params):
    """How this match is won, and a short strategy guide for your faction and this map. Read it once, at the start."""


class GetMap(Params):
    """The map: size in elmos, terrain, wind, your start position, and where metal spots and geothermal vents are.

    Metal spots limit your economy. Spots are `[x, z]`, grouped by who holds them. `reach` lists the types of `builders`, yours
    and those you could make next, that do not get to all spots that are not yours: they `cannot_reach` these, or
    `reaches_only` has the few that they get to. `unknown` is for types you do not have yet and it cannot tell. All others,
    such as aircraft, get to every spot.
    """


class GetOverview(Params):
    """A small picture of the whole map, to plan attacks and expansion with.

    `terrain` and `enemies` are rows from north to south, one character per cell from west to east. A cell is `cell` elmos
    wide. In `terrain`, `.` is open ground, `^` too steep for tanks and `~` deep water. In `enemies`, a digit is how many
    known enemy buildings can hit ground units or ships there, and `b` is unarmed buildings. Mobile enemies are not in it.
    """


class GetPath(Params):
    """How far a place is for a unit of yours, whether it can get there, and which known enemy guns cover the shortest way.

    `seconds` is the time at full speed. When `reachable` is false, the last of the `waypoints` is as near as it gets.
    `guns` are enemy buildings and `troops` armies seen lately. For aircraft both have only what is made to hit them, so
    check the way before you send bombers. `unseen` is the share of the way, from 0 to 1, that you do not see now: there
    may be more that you do not know of, so scout it first. `detour` is the way around these enemies that a `move` takes, unless the
    unit beats them; without it, there is none.
    """

    unit_id: int
    x: X
    z: Z


class CompareStrength(Params):
    """Whether units of yours would win against the known enemies at a place. Call it before you commit to an attack.

    `advantage` compares health, firepower and range: above 1.5 you should win, the higher the fewer you lose; from 0.7 to
    1.5 it can go either way; below, stay away or bring more. It is left out when nothing there can hurt you. The enemy
    side has the buildings you remember, armies seen there in the last 2 minutes, and all whose guns reach the place.
    `scouted` is the share of the place that you have had in sight or on radar lately. While it is low, `advantage` allows for an
    army as large as yours that stands there unseen, and `at_best` counts only what you know of: the truth lies between, so scout
    until the two are close. A `warning` says so, and when many are only dots on radar. `range` is the longest on each side.
    `repair_turrets` are construction turrets that repair the enemies there, which `advantage` takes into account.
    """

    x: X
    z: Z
    radius: Annotated[float | None, Field(gt=0, le=5000, description="Of the enemies. Default 1000")] = None
    group: Annotated[str | None, Field(description="Without group and unit_ids: all your armed mobile units")] = None
    unit_ids: list[int] | None = None


class ListTeams(Params):
    """The teams in the game, and which are allies and enemies."""


class ListUnits(Params):
    """Units you can see, gathered into areas, optionally by owner, kind, name or place.

    An area has its centre, and `units` by name: IDs for your factories and mobile units, counts for the rest, `unknown`
    for enemies seen only on radar. Its `health` is the mean, from 0 to 1, left out when full.
    `remembered` are enemy buildings that you saw earlier and cannot see now: they may be gone. `remembered_armed` has
    the range of the armed ones in elmos, and their places as `[x, z, last_seen]`. To attack one, give its `x` and `z`.

    Rows for single units cost far more to read, so ask for them only with a filter. `x`, `z` and `radius` go together.
    """

    scope: Annotated[Literal["own", "ally", "enemy"] | None, Field(description="Default own")] = None
    kind: Literal["builder", "factory", "combat", "building", "economy"] | None = None
    name: UnitName | None = None
    x: X | None = None
    z: Z | None = None
    radius: Radius | None = None
    detail: Annotated[
        Literal["areas", "ids", "units"] | None,
        Field(description="Default areas. ids: areas with the ID of every unit. units: a row for each unit"),
    ] = None
    limit: Annotated[int | None, Field(ge=1, le=500, description="Areas or units. Default 100")] = None


class GetUnit(Params):
    """One unit in detail: health, its queue of orders, what it can build, its states, and its missiles, if it has any."""

    unit_id: int


class GetUnitType(Params):
    """What a type of unit costs and can do. Look a unit up before you build many of it."""

    name: UnitName


class ListBuildOptions(Params):
    """What a builder or factory of yours can build, with costs. The names are what `build` and `produce` take."""

    unit_id: int


class FindBuildPosition(Params):
    """The nearest legal place for a building, to know it beforehand. A `build` order finds the same place by itself."""

    name: UnitName
    x: X
    z: Z
    radius: Annotated[float | None, Field(gt=0, le=2000, description="Elmos to search. Default 600")] = None
    facing: Facing | None = None


class ListFeatures(Params):
    """Wrecks, rocks and trees near a place, with the metal and energy that reclaiming them gives.

    They are gathered into circles, whose `x`, `z` and `radius` a reclaim or resurrect order takes. `wrecks` are the
    units that can be resurrected.
    """

    x: X
    z: Z
    radius: Radius
    detail: Annotated[
        Literal["areas", "features"] | None, Field(description="Default areas. features: a row for each, with its ID")
    ] = None
    limit: Annotated[int | None, Field(ge=1, description="Areas or features. Default 50")] = None


class Production(Params):
    name: UnitName
    count: Annotated[int | None, Field(ge=1, le=100, description="Default 1")] = None


class Order(Params):
    unit_ids: Annotated[
        list[int] | None, Field(min_length=1, description="Your own units that carry out the order")
    ] = None
    group: Annotated[str | None, Field(description="In place of unit_ids: a group of set_group")] = None
    command: Literal[
        "move",
        "fight",
        "patrol",
        "attack",
        "guard",
        "load",
        "capture",
        "repair",
        "reclaim",
        "resurrect",
        "unload",
        "build",
        "produce",
        "dgun",
        "stockpile",
        "stop",
        "wait",
        "self_destruct",
        "fire_state",
        "move_state",
        "repeat",
        "on_off",
        "cloak",
        "priority",
    ]
    queue: Annotated[
        bool | None, Field(description="true adds to the end of the queue; false, the default, replaces the queue")
    ] = None
    finish_first: Annotated[
        bool | None, Field(description="true replaces the queue, but first finishes the building under construction")
    ] = None
    x: X | None = None
    z: Z | None = None
    radius: Radius | None = None
    target_id: Annotated[int | None, Field(description="Unit ID")] = None
    feature_id: int | None = None
    name: UnitName | None = None
    facing: Facing | None = None
    count: Annotated[int | None, Field(ge=0, le=100, description="For produce, or for build up to 20: default 1. For stockpile, required")] = None
    first: Annotated[bool | None, Field(description="For produce: ahead of the rest of the queue")] = None
    together: Annotated[bool | None, Field(description="For move and fight: at the pace of the slowest")] = None
    commit: Annotated[bool | None, Field(description="For move, fight and attack: nothing calls them off")] = None
    then_produce: Annotated[
        list[Production] | None,
        Field(min_length=1, max_length=20, description="For build of a factory: what it makes as soon as it is finished"),
    ] = None
    state: (
        Literal["hold_fire", "return_fire", "fire_at_will", "hold_position", "maneuver", "roam", "low", "normal", "high"] | None
    ) = None
    enabled: bool | None = None
    shortest: Annotated[bool | None, Field(description="For move, and work such as build: not around enemies")] = None
    flee: Annotated[bool | None, Field(description="For reclaim: the builders run from enemies, and go on once it is calm")] = None


class GiveOrders(ActingParams):
    """Give orders to your units, up to 100 in a call.

    `done` counts the orders that all their units carry out. `others` lists the rest by their position in the call,
    the first being 1. `places` has the `[x, z]` of buildings that went elsewhere than you asked, by the same position.

    Fields that each command needs:
    - move, fight, patrol: `x`, `z`. `fight` moves and attacks what it meets on the way. In a `fight` the game steers your units:
      they keep their distance from enemies of shorter range, shoot at the same target, and pull back when badly hurt.
      So use it for battles. `move` and `attack` do none of that.
      `together: true` has them arrive at the same time: all go as fast as the slowest, until one has an enemy in reach. Use it
      whenever fast and slow units attack together.
    - attack, dgun: `target_id`, or `x`, `z`. An `attack` goes on when the target gets out of sight: the units go to where it was
      last known, and attack it once it is found. Nor need it be in sight when you order it: `last_seen` then says where they go.
    - guard, load, capture: `target_id`. Construction turrets need no guard: they help build and repair what is in reach.
    - repair: `target_id`, or `x`, `z`, `radius`
    - reclaim: `target_id`, `feature_id`, or `x`, `z`, `radius`. Outside your base, set `flee: true`: when armed enemies come near,
      the builders run to the nearest safe turret or factory, and go on 15 seconds after the last sign of danger. After 90
      seconds of danger they give up and are idle.
    - resurrect: `feature_id`, or `x`, `z`, `radius`
    - unload: `x`, `z`, optional `radius` (default 100)
    - build: `name`, `x`, `z`, optional `count`, `radius` (default 600) and `facing`. For builders. Each building goes to
      the nearest legal place within `radius` of `x`, `z`, clear of all that is queued, and an extractor to the nearest
      free spot, by the way that the builders walk, so roughly the right position is enough. A half-built one of the same
      type near there, with nobody at it, is finished instead: `resumed` has its ID. All `unit_ids` build it together, without those listed in
      `cannot_reach`, which have no way there.
      Give a factory `then_produce`, such as `[{"name": "armck", "count": 2}]`: it starts on that the moment it is
      finished. Without it, it stands idle until you have heard of it and answered.
    - produce: `name`, optional `count`. For factories; added to the end of the queue. `first: true` puts it right
      behind the unit under construction, for something urgent, and makes it once even if the factory repeats.
    - stockpile: `count`, how many missiles a silo or an anti-nuke keeps. It builds them by itself, and starts with its
      limit. 0 builds no more. Each costs metal and energy: get_unit_type has `missile`.
    - stop: nothing. It drops all orders; a factory clears its queue, and finishes the unit under construction.
    - wait: nothing to pause, `enabled: false` to carry on. The queue is kept.
    - self_destruct: nothing. Given again during the countdown, it cancels.
    - fire_state: `state` of hold_fire, return_fire or fire_at_will
    - move_state: `state` of hold_position, maneuver or roam
    - repeat, on_off, cloak: `enabled`
    - priority: `state` of low or normal, and in Zero-K also high. For builders, construction turrets and factories. When
      metal or energy is short, low ones get only what the others leave, so give low to what can wait.

    wait and the states, from fire_state to priority, apply at once and leave the queue alone.

    A missile silo launches with `attack`, as soon as a missile is ready, and once for each order. The result then has
    `launch`: how many are `ready`, how far the next one is, and `covered_by`, the enemy anti-nukes you know of that
    can stop a missile aimed there.

    `abandoned` lists half-built buildings that nobody builds any more because of the order, and that will decay. Unless
    you meant that, have a builder `repair` its `unit_id`. `finish_first: true` avoids it.

    With move, build, repair, reclaim, resurrect, capture, load and unload, units go around the enemies you know of, when these are too strong for them and
    there is a way around. `route` then has what it `avoids`, and its `length` against the `shortest`. They do not turn off for enemies that show up
    later. `shortest: true` has them go straight through.

    `route` also warns, but the order goes on all the same: `enemies` are those that still can fire at the units on the way,
    `advantage` is that of the units over all of them as in compare_strength, and `danger_at` where it begins. For a `move`, `stops_at` is where they
    stop, because there is no way to the place, and `length` against `direct` shows a long way. Unless you accept that, stop them.
    No `route` means that you know of no danger, not that there is none.

    `commit: true`, for a move, fight or attack, means that they go through with it: they do not fall back from enemies that outrange
    them, nor do withdraw, evade, retreat and avoid_guns call them off. Give it when the attack is worth losing them.

    `kept_back` lists the units that turn back before they get there, because their group has `stay_within`. Cancel that
    or `remove` them if you mean it.

    `evading` lists the units that run from enemies, because their group has `evade`. They carry out the order once it is calm.

    To chain orders for a unit, such as several buildings, set `queue: true` on all but the first. Queueing an order the
    unit already has cancels it. Units that have died are left out, and the result lists them in `skipped`; the others
    carry out the order. `retreating` counts the units of a `group` that are left out because they retreat.

    `returns_to` names the groups whose script or standing order takes the units back once they have been idle for 5
    seconds. To keep them where you sent them, `remove` them from the group. `taken_from` names those that lose the units,
    since patrol and guard never end: `add` them to give them back.
    """

    orders: Annotated[list[Order], Field(min_length=1, max_length=100)]


class PlannedStep(Params):
    name: UnitName
    count: Annotated[int | None, Field(ge=1, le=20, description="Default 1")] = None
    dx: Annotated[float | None, Field(description="Elmos east of your start. Default 0. Extractors need none")] = None
    dz: Annotated[float | None, Field(description="Elmos south of your start. Default 0")] = None
    then_produce: Annotated[
        list[Production] | None,
        Field(min_length=1, max_length=20, description="For a factory: what it makes as soon as it is finished"),
    ] = None


class PlanOpening(ActingParams):
    """Plan what your commander builds first. The game gives the orders in the first moment of the match, before you hear of it.

    Call this in the lobby, or whenever the match has not started. The plan stays for your later matches too, until you
    give another. The steps are built in order, near where you start, each on the nearest free place; extractors on the nearest metal
    spots. In Beyond All Reason, you need not know your faction: names of any one work, and the game takes what yours has in their place.
    A sound opening is 2 or 3 extractors, 2 to 4 energy buildings (solar when you do not know the wind), a factory that makes 1 or 2
    constructors first, and then more energy: `[{"name": "armmex", "count": 3}, {"name": "armsolar", "count": 2},
    {"name": "armlab", "dz": 200, "then_produce": [{"name": "armck", "count": 2}, {"name": "armpw", "count": 3}]},
    {"name": "armsolar", "count": 3}]`.
    """

    steps: Annotated[list[PlannedStep], Field(min_length=1, max_length=20)]


class Retreat(Params):
    """A member that is hurt goes to `x`, `z`, waits there for repairs, and then rejoins the group."""

    x: X
    z: Z
    below: Annotated[float | None, Field(gt=0, lt=1, description="Health at which it leaves. Default 0.3")] = None
    until: Annotated[float | None, Field(gt=0, le=1, description="Health at which it rejoins. Default 0.9")] = None


class Withdraw(Params):
    """The whole group goes back to `x`, `z` when it would lose to the enemies in front of it, and attacks none like that."""

    x: X
    z: Z
    below: Annotated[
        float | None, Field(gt=0, le=10, description="`advantage` as in compare_strength. Default 0.7")
    ] = None


class AttackWhenGathered(Params):
    """The members gather at `x`, `z`. Once `count` are there, they fight their way to the target."""

    count: Annotated[int, Field(ge=1, le=500)]
    x: X
    z: Z
    target_x: X
    target_z: Z
    repeat: Annotated[
        bool | None,
        Field(description="true: units that join later gather for the next attack. Default: one attack by all"),
    ] = None
    together: Annotated[
        bool | None, Field(description="Default true: they go at the pace of the slowest. false: each at its own")
    ] = None
    commit: Annotated[bool | None, Field(description="true: once they attack, nothing calls them off")] = None


class Defend(Params):
    """The members wait at `x`, `z`, and fight enemies that come within `radius` of it, or that shell you from somewhat further out."""

    x: X
    z: Z
    radius: Annotated[float, Field(gt=0, le=5000, description="Elmos")]
    help_radius: Annotated[
        float | None,
        Field(gt=0, description="Also go to builders of yours that are attacked this near. The nearest group goes"),
    ] = None
    strict: Annotated[
        bool | None,
        Field(description="true: never leave `radius`, neither to chase nor to stop artillery. Not with help_radius"),
    ] = None


class Scout(Params):
    """The members look at every part of the area that was out of sight for `every` seconds, then return.

    Leave out `x`, `z` and `radius` for the whole map. What they find comes as enemy_spotted.
    """

    x: X | None = None
    z: Z | None = None
    radius: Radius | None = None
    every: Annotated[float | None, Field(ge=30, le=3600, description="Default 120")] = None


class AvoidGuns(Params):
    """Ground units and ships stop before the reach of enemy defences you have seen, unless told to fight there."""

    min_range: Annotated[
        float | None, Field(gt=0, le=2500, description="Ignore guns with less. Default 800: light turrets")
    ] = None


class Evade(Params):
    """A member runs from enemies that are too strong for it before they fire, and cloaks if it can: for your commander."""

    x: Annotated[float | None, Field(description="A safe place. Default: the nearest safe turret or factory")] = None
    z: float | None = None
    cloak: Annotated[bool | None, Field(description="Default true, with energy to spare")] = None


class StayWithin(Params):
    """The members never leave this area, such as a commander the base: at its edge they turn back."""

    x: X
    z: Z
    radius: Radius


class BalanceEconomy(Params):
    """Builders add `power` when energy is about to run out, or `build_power` when metal piles up, near `x`, `z`."""

    x: X
    z: Z
    radius: Annotated[float, Field(gt=0, le=2000, description="Elmos")]
    power: Annotated[str | None, Field(description="Energy building")] = None
    build_power: Annotated[str | None, Field(description="Construction turret or factory")] = None
    limit: Annotated[int | None, Field(ge=1, le=100, description="Buildings until it ends. Default 10")] = None


class Rebuild(Params):
    """Builders replace these buildings whenever one is destroyed."""

    unit_ids: Annotated[
        list[int],
        Field(min_length=1, max_length=200, description="Buildings of yours, added to those the group rebuilds already"),
    ]


class ClaimMetal(Params):
    """Builders put an extractor on every free metal spot in the area, the shortest walk first.

    For 3 minutes they skip spots near where an enemy killed a builder.
    """

    name: Annotated[str, Field(description="Extractor to build")]
    x: X
    z: Z
    radius: Radius
    turret: Annotated[
        str | None, Field(description="Light turret to build beside each, against raiders. The same builders make it")
    ] = None


class Reclaim(Params):
    """Builders reclaim the wrecks in the area for metal, as they come."""

    x: X
    z: Z
    radius: Radius


class SetGroup(ActingParams):
    """Make or change a named group of your units, and give it standing orders that it follows by itself.

    Use this for whatever should happen faster than you can react, or again and again: each saves you many calls.
    Everything you leave out stays as it is. A call can do it all: `{"group": "army", "add": [5, 6], "join_from": [9],
    "retreat": {"x": 500, "z": 600}, "withdraw": {"x": 500, "z": 600}, "avoid_guns": {}, "attack_when_gathered": {"count": 10, "x": 900, "z": 800,
    "target_x": 4000, "target_z": 4000, "repeat": true}}`.

    - A unit is in one group at most. `give_orders` takes `group` instead of `unit_ids`.
    - A group has one standing order of each kind. Giving it again replaces it, except that `rebuild` adds buildings.
      Only one of attack_when_gathered, defend and scout, and none of them with stay_within.
    - retreat: choose a place with construction turrets or builders, because units repair themselves slowly.
    - withdraw: give it to every army, because one that meets a stronger enemy is dead before you can answer. It goes
      before your direct orders, but not the player's. While the group withdraws, orders to the `group` leave its units out. To
      send them anyway, give `commit: true` or `unit_ids`, or cancel it. attack_when_gathered and defend hold back until `advantage` is a quarter above `below`.
    - evade: give it to your commander, in a group of its own, because it can be dead before you have read of a threat. It goes before your
      direct orders, but not the player's. The unit keeps its orders and goes on with them after 15 seconds of calm, or drops them when enemies
      are still there after 90. An order with `commit: true` goes ahead.
    - attack_when_gathered: with `join_from` and `repeat`, a factory sends one wave after another.
    - avoid_guns: a `fight` or `attack` that leads to a place within the gun's reach is an assault, and goes ahead.
    - stay_within: goes before your own orders, but not the player's. Units still build and shoot across the edge.
    - balance_economy, rebuild, claim_metal, reclaim: idle builders of the group do this, in this order, so give it
      builders with nothing else to do. They hold off while armed enemies are near. A building that you or the player
      removes on purpose is not rebuilt.
    - balance_economy: choose open ground, away from where factories let units out.

    Direct orders, yours or the player's, go before the other standing orders. An order to a `group` leaves out the members that are
    retreating. A unit that was ordered elsewhere goes back to its standing order 5 seconds after it is done, or 30 after
    an order from the player. `add` it for that to happen at once, or `remove` it to have it stay.
    """

    group: Annotated[str, Field(min_length=1, max_length=40, description="A name you choose, such as army")]
    add: Annotated[list[int] | None, Field(description="Units to add. They leave the group they were in")] = None
    remove: list[int] | None = None
    join_from: Annotated[
        list[int] | None,
        Field(description="Factories whose new units join by themselves. Replaces the list; [] ends it"),
    ] = None
    join_kind: Annotated[
        Literal["combat", "builder"] | None, Field(description="Which of their units join. Starts as combat")
    ] = None
    retreat: Retreat | None = None
    withdraw: Withdraw | None = None
    evade: Evade | None = None
    attack_when_gathered: AttackWhenGathered | None = None
    defend: Defend | None = None
    scout: Scout | None = None
    avoid_guns: AvoidGuns | None = None
    stay_within: StayWithin | None = None
    balance_economy: BalanceEconomy | None = None
    rebuild: Rebuild | None = None
    claim_metal: ClaimMetal | None = None
    reclaim: Reclaim | None = None
    cancel: Annotated[list[StandingOrder] | None, Field(description="Standing orders to end")] = None
    disband: Annotated[bool | None, Field(description="true removes the group and its standing orders")] = None


class ListGroups(Params):
    """Your groups, each with its place, the types and current orders of its units, and how far each standing order is.

    `health` is the mean, from 0 to 1, left out when full. `x`, `z` is the middle of its units, most are within `spread` of
    it, and the last is `farthest` away: gather a group that is strung out before it fights.
    """

    group: Annotated[str | None, Field(description="Only this one, with the IDs of its units")] = None


class RunScript(ActingParams):
    """Have the game run a Lua script for one group, at game speed and without further calls from you.

    Use it for what no standing order does, such as raiding several places in turn or dodging: what you would otherwise do
    by watching and ordering again and again. It replaces the script that the group had. The answer has the mistakes that
    show at once, with their line; a later one comes as a script_failed event.

    With `name` alone, it runs a script of the library, which list_scripts shows. With `code`, it runs your own and keeps
    it in the library under `name`, for this match and later ones. Write it for any map, with places and types in `args`.

    The script has `args` and these functions:
    - wait(seconds): every loop needs one. wait_for(event, seconds) returns the event, or nil when the time is over:
      under_attack, commander_threatened, unit_destroyed, unit_finished, enemy_spotted or enemy_destroyed, with unit_id, name, x and z.
    - my_units(): IDs of the group's units that it may command now. Ask again after each wait, because units die.
    - enemies_near(x, z, radius): those you see, nearest first, each with unit_id, x, z, distance, and name, range (0 when
      unarmed) and is_building, which are nil for one seen only on radar.
    - give_orders({command = "move", x = 1, z = 2}): one order or a list, as in the tool give_orders. Without unit_ids, all
      of my_units() carry it out. Returns a list with `ok` and `error` for each.
    - get_unit, list_units, list_features, find_build_position, get_path, get_unit_type, get_summary: as the tools, with
      one table, such as get_unit({unit_id = 5}), which is nil for a unit that is gone or out of sight.
    - tell(text): sends you a script_message event, up to 5 a minute. Only for what you must act on.
    - time(): game seconds. Of Lua, there is math, table.insert, remove and sort, string.format, sub, lower, upper and
      plain find, and the basics, without pcall and require.

    Example: `while #my_units() > 0 do for _, e in ipairs(enemies_near(args.x, args.z, 900)) do if e.range == 0 then
    give_orders({command = "attack", target_id = e.unit_id}) break end end wait(2) end`

    It sees what you see and commands only its group. Direct orders, yours or the player's, go first: they borrow a
    unit, which goes back to the script's last order when it is done. While all units are away, the script pauses. The
    group keeps retreat, withdraw, evade, avoid_guns and stay_within, and no
    other standing orders.
    """

    group: Annotated[str, Field(description="A group of set_group")]
    name: Annotated[
        str, Field(min_length=1, max_length=40, pattern=r"^[\w-]+$", description="Such as raid_extractors")
    ]
    code: Annotated[str | None, Field(max_length=16000, description="Lua. Leave out to run one of the library")] = None
    description: Annotated[
        str | None, Field(max_length=300, description="With code: what it does and which args it takes, for later matches")
    ] = None
    args: Annotated[dict[str, Any] | None, Field(description="Values for the script, such as places")] = None


class StopScript(Params):
    """Stop the script of a group. Its units keep the orders they have."""

    group: str


class ListScripts(Params):
    """The scripts you run, and the library of those you can run by name, the best record first.

    In `running`, `units` is how many each may command now, and `problem` why its last failed order failed. In `library`,
    `record` is from all matches so far. `may_write` is false when the player lets you run only these.
    """

    name: Annotated[str | None, Field(description="Only this one of the library, with its code")] = None


class SetUpdates(Params):
    """Change when you get an update about the game. Returns the settings now in force.

    To steer a fight yourself, set `micro_seconds` along with your first orders in it, and then go on with short give_orders
    and `then_wait`. Do so when it decides much, such as your commander in danger or your main attack. Every step costs the
    user, so let set_group and run_script have the rest.
    """

    micro_seconds: Annotated[
        float | None,
        Field(ge=0, le=300, description="For so many game seconds, updates come 1 second after an event, and every 5 seconds "
              "without one. A fight that you know of comes as one `fight` event every 5 seconds. Then it ends by itself. 0 ends it now"),
    ] = None

    interval_seconds: Annotated[
        float | None, Field(ge=5, le=600, description="Game seconds between scheduled updates. Starts at 60")
    ] = None
    min_gap_seconds: Annotated[
        float | None, Field(ge=1, le=120, description="Least seconds between two updates. Starts at 20. A new fight, heavy losses, a threatened commander, the start of the match, a new idle factory and nukes do not wait for it")
    ] = None
    wake_on: Annotated[
        list[EventName] | None,
        Field(
            description="Events that send an update at once; the others wait for the next one. Replaces the list, "
            "which starts as game_start, game_over, under_attack, commander_threatened, fell_back, heavy_losses, outmatched, unit_idle, army_idle, unit_destroyed, factory_blocked, "
            "metal_piling_up, standing_order_ended, group_empty, and the script, missile and nuke events"
        ),
    ] = None


class SetGameSpeed(Params):
    """Pause or resume the game, or change its speed. Only when the player asks for it.

    They want to play at the speed they set, so never slow the game down or pause it to gain time to think.

    It works while you are the only LLM with a team, and either play the player's own team or the player only watches.
    Otherwise the speed is the player's to change, so ask them. A paused game sends no updates.
    """

    speed: Annotated[float | None, Field(ge=0.1, le=20, description="1 is normal")] = None
    paused: bool | None = None


class Lesson(Params):
    text: Annotated[str, Field(min_length=1, max_length=240, description="One or two sentences")]
    replaces: Annotated[int | None, Field(description="ID of a lesson that this one improves or takes in")] = None


class SaveLessons(Params):
    """Keep short lessons for later matches. Every chat reads them, as `lessons`, when it gets its team.

    Save what would have made you play this match better: a mistake of yours, or what worked against you or for you. Say what
    to do and when, so that it holds on any map, as in "Scout for anti-air right before each bombing run: flak that went
    up since the last look cost me 12 bombers". Leave out what the guide or a tool's description says, unless you did not
    follow it, and never advise to slow the game down. There is room for 12, and each costs every later match, so save 3 at
    most in a match, and rather improve one with `replaces` than add one like it. Those with `by_player` are the player's to change.

    It works during a match, after it, and in the lobby. Call it side by side with other calls.
    """

    add: Annotated[list[Lesson] | None, Field(max_length=12)] = None
    remove: Annotated[list[int] | None, Field(description="IDs of lessons that proved wrong")] = None


class JoinWithCode(Params):
    """Take the team that has this code, from the lobby or the match. The player gives you the code.

    You leave the team you had. First tell the user what came of it, as `tell_user` in the result says.
    Then follow the `instructions` there.
    """

    code: Annotated[Code, Field(description="Four digits, such as 4827")]


class WaitForUpdate(Params):
    """Wait for the next update about the game, and return it.

    Returns at once if something happened since you last called. The first update has the `summary` that get_summary
    gives, and the one with game_start an `opening` with what your first orders need. Later ones have `changes`: what differs from the update before, with the new number of each type of unit that
    changed. `expense` is only given when it is less than `pull`. `events` in one area are merged, with the place and
    time of the first. An update has a `seat` when your team has changed. Unless your `instructions` say
    otherwise, call this whenever you have nothing left to do. After a game_over event, do what `next_step` says. If it times out, `problem` says why you cannot play, if you cannot.

    commander_threatened means that `enemies` worth `enemy_metal` can reach your commander within seconds, the nearest at
    `distance`, or that it is losing health below half. Move it to your defences at once, or bring help.
    unit_idle and army_idle name units that have carried out all their orders. Until yours come, builders help others and
    armed units answer attacks near them.
    fight comes with `micro_seconds`, and sums up a fight since game second `since`: `metal_lost` with your units that died there, `metal_killed`
    with the enemies, and how it stands now: your `advantage` over the `enemies` there. Below 0.7, pull back.
    fell_back means that `count` units at `x`, `z` were losing to an `enemy` that shoots further and keeps away. They
    have gone to `to_x`, `to_z`. Answer with something faster or of longer range, or stay by your turrets.
    heavy_losses means that a group, or the units in `unit_ids`, has lost the share `lost` of its value in this fight. It comes at each
    further quarter. `advantage` is how the rest stands against the `enemies` there: below 0.7, pull back at once.
    outmatched means that the standing order withdraw took a group back (`withdrew`), or keeps it from an attack at
    `x`, `z` (`held`). Bring more, or something else, before you send it again.
    An under_attack or unit_destroyed event names the `attackers` that you can identify. `unknown_attacker`
    has where the shots of others came from, such as `{"NE plasma": 600}`: plasma from the north-east, and from at least 600
    elmos away, since you see no enemy nearer. Scout there, or answer with what has a longer range. A factory_blocked event means
    that `blocked_by`, a new unit, cannot leave the factory: move it, or reclaim the building in its way.
    metal_piling_up means that much metal lies unspent, and what it `lacks`. For build_power, use idle builders, add construction
    turrets by your factory, more constructors or another factory. For factory_orders, give your idle factories work. For
    energy, build that first.
    missile_ready, missile_launched and missile_result are about your own nukes and other missiles. A result is `landed`,
    with what you saw it destroy, or `intercepted`: an anti-nuke covers that target, so do not just send another.
    enemy_nuke_launched does not say where the nuke goes.
    """

    timeout_seconds: Annotated[
        float | None,
        Field(gt=0, description=f"Return without an update after this many real seconds, at most {MAX_WAIT_SECONDS}. "
              "Mostly best left out"),
    ] = None


class CallTool(Params):
    """Call a tool that an update of this server added or changed, if your own list of tools is still the old one.

    `server_updated` in a result says when to use this. Without `name` it returns those tools, with their parameters.
    """

    name: Annotated[str | None, Field(description="The tool to call")] = None
    arguments: Annotated[dict[str, Any] | None, Field(description="Its parameters")] = None


PLAN_OPENING = "plan_opening"
SAVE_LESSONS = "save_lessons"
QUERIES: dict[str, type[Params]] = {
    "get_summary": GetSummary,
    "get_guide": GetGuide,
    "get_map": GetMap,
    "get_overview": GetOverview,
    "get_path": GetPath,
    "compare_strength": CompareStrength,
    "list_teams": ListTeams,
    "list_units": ListUnits,
    "get_unit": GetUnit,
    "get_unit_type": GetUnitType,
    "list_build_options": ListBuildOptions,
    "find_build_position": FindBuildPosition,
    "list_features": ListFeatures,
    "list_groups": ListGroups,
    "list_scripts": ListScripts,
}
ORDERS: dict[str, type[Params]] = {
    "give_orders": GiveOrders,
    PLAN_OPENING: PlanOpening,
    "set_group": SetGroup,
    "run_script": RunScript,
    "stop_script": StopScript,
    "set_updates": SetUpdates,
    "set_game_speed": SetGameSpeed,
    SAVE_LESSONS: SaveLessons,
}
METHODS = QUERIES | ORDERS
WAIT_FOR_UPDATE = "wait_for_update"
JOIN = "join"
CALL_TOOL = "call_tool"


def shorten_schema(schema: Any) -> Any:
    """Without what only repeats the parameters' names or says that an optional one may be null.

    The LLM reads the tools again at every step.
    """
    if isinstance(schema, list):
        return [shorten_schema(item) for item in schema]
    if not isinstance(schema, dict):
        return schema
    short = {}
    for key, value in schema.items():
        # Parameters may have the names of keywords, such as `name`.
        if key in ("properties", "$defs"):
            short[key] = {name: shorten_schema(item) for name, item in value.items()}
        elif key == "anyOf" and {"type": "null"} in value and len(value) == 2:
            short |= shorten_schema(next(item for item in value if item != {"type": "null"}))
        elif key != "title" and not (key == "default" and value is None):
            short[key] = shorten_schema(value)
    return short


def describe(name: str, params: type[Params]) -> Tool:
    schema = shorten_schema(params.model_json_schema())
    # The tool carries the docstring already.
    schema.pop("description", None)
    return Tool(
        name=name,
        description=inspect.getdoc(params),
        input_schema=schema,
        annotations=ToolAnnotations(
            read_only_hint=name not in ORDERS and name != CALL_TOOL,
            destructive_hint=name in ("give_orders", CALL_TOOL),
            open_world_hint=False,
        ),
    )

