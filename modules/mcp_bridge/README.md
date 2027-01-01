# MCP bridge

Lets MCP clients (LLMs, or people working through one) play teams in a match, each its own.

```
MCP client  <-- stdio -->  server  --\
MCP client  <-- stdio -->  server  ---- TCP, 127.0.0.1 -->  widget (LuaUI)  <-->  gadget (LuaRules)
```

- The widget listens, and every MCP server connects to it. It decides which client plays which team.
- The gadget answers queries, gives orders and sends updates. It reads through `CallAsTeam`, so the engine limits each
  client to what its own team can see.
- A client can play an open team, or the local player's own. A team is open when its AI in the lobby is `Inactive AI`
  (`NullAI`), which comes with the engine and does nothing. The add-on below adds the same one, with a code, as `AI over
  MCP`.
- The bridge runs in every match, unless the player turns the "MCP Listener" widget off. It does nothing in replays, or when another human player is in the game. Spectators are
  fine, so the local player can watch AIs play each other.
- Only a widget from an archive gets `socket`; a copy in the user's `LuaUI/Widgets` does not.
- The game knows nothing of the bridge. The engine loads this repository on top of it, as a mutator: see the
  [main README](../../README.md#how-it-reaches-the-game).
- What the bridge must know of the game itself is in `game_facts.lua` and `ui_facts.lua`. In Zero-K, `zero_k/env.lua` puts the
  files of `zero_k` in their place, and gives the rest what it uses of BAR's shared code.

| File | Holds |
| --- | --- |
| `widgets/api_mcp_bridge.lua` | The widget: requests in, answers and updates out, `WG.mcpBridge` |
| `widgets/gui_mcp_panel.lua` | The panel that shows and changes who plays which team |
| `lobby/gui_mcp_ai_list.lua` | An add-on for the lobby, which `bar-mcp --install-lobby` copies there |
| `lobby/picks.lua` | Which client the player picked for which team in the lobby |
| `listener.lua` | The TCP listener, for the widget and the lobby add-on |
| `client_setup.lua` | The settings for MCP clients that the panel and the lobby add-on show |
| `client_names.lua` | Names for clients, for both too |
| `client_watch.lua` | Notices the AIs that nobody plays, or whose LLM has stopped |
| `seats.lua` | Which client plays which team |
| `teams.lua` | Which teams may be played, their names and factions |
| `gadgets/api_mcp_bridge.lua` | The gadget: runs methods as a team, records events, gives checked orders in synced code |
| `gadgets/mcp_game_hooks.lua` | What the bridge needs from the game's own gadgets: missile counts and the names of AIs |
| `queries.lua` | Read-only methods |
| `overview.lua` | `get_overview` and `get_path` |
| `guide.lua` | The strategy guide of `get_guide` |
| `orders.lua` | Methods that act |
| `groups.lua` | A client's groups of units, with `set_group` and `list_groups` |
| `standing_orders.lua`, `standing_orders/` | The kinds of standing orders, a file for each |
| `lessons.lua` | What clients learned in earlier matches, kept in `LuaUI/Config/MCPLessons.json`, or `MCPLessonsZeroK.json` for Zero-K |
| `lobby/lessons_window.lua` | The lobby's window for them |
| `scripts/library.lua` | The scripts that can be run by name, with their records, kept in `LuaUI/Config/MCPScripts.json` |
| `scripts/ready_made.lua` | The scripts that come with the game |
| `lobby/scripts_window.lua` | The lobby's window for the library |
| `idle_units.lua` | What units do that have run out of orders |
| `combat_micro.lua` | Steers units in a fight |
| `errands.lua` | Which units are still on an order to go `together`, or to `commit` |
| `pace.lua` | Has units that go together arrive together |
| `scripts/runner.lua` | The scripts that a client writes: what they may call, and when they run |
| `scripts/sandbox.lua` | Runs one script, cut off from the rest of the game |
| `order_names.lua` | What a unit is doing, in the names of `give_orders` |
| `order_message.lua` | An order on its way from unsynced to synced code |
| `game_speed.lua` | `set_game_speed`, which the widget runs itself |
| `unit_kinds.lua` | Sorts unit types into kinds, and tells which need orders |
| `build_places.lua` | Finds the nearest legal place for a building, or says why there is none |
| `routes.lua` | The way that units take, and the known enemies that can fire at them on it |
| `detours.lua` | Ways around these enemies |
| `flight.lua` | Has builders that reclaim with `flee` run from enemies |
| `reach.lua` | Whether builders can get to where they are to build |
| `lost_extractors.lua` | The extractors that a team lost and has not replaced |
| `waiting.lua` | Whether a `wait` order holds a unit |
| `unseen_attackers.lua` | What a player can tell of an attacker out of sight |
| `build_sites.lua` | Where buildings are queued, so that new ones do not cancel them |
| `enemy_memory.lua` | The enemy buildings that a team saw and cannot see now |
| `missiles.lua` | The units that build and keep missiles, and the anti-nukes that cover a place |
| `missile_flights.lua` | Follows each missile from its launch to where it ends, for the events |
| `codes.lua` | The codes with which clients join |
| `instructions.lua` | What each client is for, as the player wrote it |
| `kept_state.lua` | What a saved game keeps of a client's groups, scripts and settings |
| `snapshot.lua` | Turns tables into text and back, for that |
| `opening.lua` | What a client needs for its first orders |
| `planned_opening.lua` | The opening that a client plans before the match |
| `unfinished.lua` | Finds the half-built buildings that an order leaves behind |
| `demand.lua` | What wants the team's metal and energy |
| `first_production.lua` | What new factories are to make first |
| `areas.lua` | Gathers units and features into areas |
| `enemy_groups.lua` | Follows the enemies in sight or on radar, for `enemy_groups` of `get_summary` |
| `commander_watch.lua` | Notices enemies that come for a commander |
| `strength.lua` | `compare_strength` |
| `pursuits.lua` | Keeps an `attack` going while its target is out of sight |
| `sight_map.lua` | When the team last saw each part of the map, for that |
| `turrets.lua` | Keeps construction turrets at work |
| `factory_exits.lua` | Finds factories with a unit that does not get out |
| `updates.lua` | When an update is sent, and the events it carries |

## Who plays what

A client that connects gets, in this order: the team it had earlier in this match, if that is free; the team that the
player chose it for in the lobby; the free open team with the lowest ID that was not chosen for another client; or, in a
match without open teams, the local player's own team. Otherwise it waits without a team. A client with `own_team` in its
`hello` helps the player: it gets a team chosen for it, or the local player's own team, or none. The player can also
choose in the lobby who helps them, and then nobody else gets their team by itself.
The player changes this in the panel at any time. A client plays one team at most, and a team has one client at most. A
team whose client leaves stands idle until another takes it.

### In the lobby

The lobby add-on listens on the same port while no match runs, and greets clients as a match does, with a `seat` that has
no team. It gives the player and each AI over MCP a code of their own, of four digits, shown on their rows. A
client that joins with a code sends it as its `client_key`, so the code alone says which team is its. A
client without one gets no place in the lobby, and is told to ask the player for a code.

The player's own row has a code only while help is turned on, in the "AI help" tab that the add-on adds to the lobby's advanced options. That
is the engine setting `MCPPlayerHelp`, 0 unless the player turns it on. While it is off, no chat gets the player's team by
itself, in the lobby or in the match.

An AI over MCP is a `NullAI` with the option `mcp_client`, which holds the code;
the match reads it with `Spring.GetAIInfo`. As the match starts, the one for the player's own team goes into the option
`mcp_player_client`, which is `none` if the player wants no help. It is no option for players to set, so `modoptions.lua`
does not list it. In the match, the panel shows the codes of the teams that nobody plays, and they still work.

A client has one place at most, as an AI or as the helper. A code is for one client: the add-on rejects a second one while
the first is connected, and the player can ask for a new code, which ends the old one. An AI that was cloned in the lobby
becomes an "AI over MCP" with a code of its own.

Each place has instructions that say how its client should behave. `instructions.lua` has the defaults: a helper carries out
the player's orders and nothing more, and an AI plays to win by itself. The player edits them in the lobby. The text for
the helper and the one for every AI are engine settings (`MCPPlayerInstructions1` and `MCPAiInstructions1`, and further
numbers for longer texts), so they also hold in matches without the add-on. An AI with a text of its own has it, encoded, in
its option `mcp_instructions`.

The client hears of its place at once, in a `seat` with `lobby`, and again when the place, the map or the players change.
A `seat` without `lobby` says that the player took the place away.

### `WG.mcpBridge`

For the panel. It exists while the widget runs.

| Function | Result |
| --- | --- |
| `GetVersion()` | A number that changes whenever any result below would |
| `GetStatus()` | `{ listening = boolean, port = integer, problem = string? }` |
| `GetTeams()` | A list by team ID: `teamID`, `name`, `isOwn` (boolean), `clientID` (nil while nobody plays it), `code` (nil if the lobby gave none), `warning` (nil while all is well) |
| `GetClients()` | A list by client ID: `clientID` (integer), `name` (unique, such as `claude-code 2`), `teamID` (nil while waiting) |
| `Assign(teamID, clientID)` | Gives the team to the client, taking each from its present partner. With nil for `clientID`, frees the team |

A `warning` says why an AI over MCP is not being played, for the panel to show: `missing` when it has had no client for 20
seconds of the match, `silent` when the LLM of its client has made no call for 30 seconds since the start or since it got the
team, and `quiet` when it made none for 90 seconds later on. The seconds are real ones. An Inactive AI and the player's own
team get none, because they need no LLM.

## Protocol, version 2

UTF-8 JSON, one object per line (`\n`), at most 1 MiB per line. The widget listens on `127.0.0.1:51235`; the port is
`BAR_MCP_PORT` for the server and the `MCPBridgePort` engine config value for the widget. Any number of servers connect
to that one port, and each tries again every half second while there is no game.

### Connecting

The server speaks first. The widget answers `welcome`, or `rejected` and closes. A first line that is not a valid
`hello` closes the connection, which also keeps web pages out: a browser can reach the port, but begins with HTTP.

```json
{"type":"hello","protocol":2,"name":"claude-code","client_key":"9f3a","reports_activity":true,"previous":{"game_id":"ab12","team_id":1}}
{"type":"welcome","protocol":2,"game_id":"ab12","game":"Beyond All Reason","map":"Supreme Isthmus v2.1"}
{"type":"rejected","reason":"this game speaks protocol 2, not 1"}
```

`name` is what the player sees in the lobby and the panel. `client_key` is letters and digits that stay the same while the
server runs, by which the match knows the client chosen in the lobby, or the code that the client joined with. `own_team` is `true` for a
client that is to help the player, and else left out. `reports_activity` is `true` for a server that sends `activity`. `previous` is the last seat the server had, left out when it had none.

### Seats, widget to server

Follows every `welcome`, and comes again whenever the player changes the client's team. Without `team_id`, the client
has no team, and `reason` says why.

```json
{"type":"seat","team_id":1,"team_name":"Red","role":"ai","starting":true,"instructions":"You play this AI on your own..."}
{"type":"seat","reason":"The player has not given you a team yet"}
{"type":"seat","reason":"The player picked you to play as \"Red(1)\", on Team 2. ...","lobby":{"role":"ai","name":"Red(1)","team":2,"faction":"Random","map":"Supreme Isthmus v2.1","players":[{"name":"Player","team":1,"faction":"Armada","is_ai":false}]}}
```

In a match that comes from a saved game, a `seat` with a team has `loaded`: `id`, another each time that a game is loaded,
and `time`, the game seconds from which it goes on. The server then drops the updates it still holds, and tells the LLM.

`starting` is `true` until the match has run for a minute, so while the client may still expect `game_start`. The server then waits up to 3 seconds for the first update before it
tells the LLM of its team, so that both come in one step.

`role` is `ai`, or `helper` for the player's own team, and `instructions` is what the player wants the client to do. Before a
match they are in `lobby`, which comes only then. `team` is the side as the
lobby numbers it. The lobby numbers no teams as the match does, so there is no `team_id` yet.

`lessons` is what clients read of [earlier matches](#lessons), left out when there is nothing: a list of `id`, `text`, and
`by_player` for those of the player. The server passes them on with the news of a team, and only if they differ from those
that the LLM read last.

Updates from before a `seat` belong to the earlier team, so the server drops the ones it still holds. An answer to a
request sent before it may still arrive after it.

### Requests, server to widget

```json
{"type":"request","id":7,"method":"get_unit","params":{"unit_id":1234}}
{"type":"response","id":7,"ok":true,"result":{}}
{"type":"response","id":7,"ok":false,"error":"Unit 1234 is not visible or does not exist"}
```

`id` is an integer the server picks. Answers may come in another order. Without a team, every request fails but `save_lessons`,
which the lobby answers too.

### Activity, server to widget

```json
{"type":"activity","active":true}
```

`active` is `true` when the LLM calls a tool, `wait_for_update` included, and `false` when no call is running any more. The
connection says nothing of that, because it lasts as long as the server does. A server that pushes updates over the
channel sends none, because its LLM makes calls only when it has something to do.

```json
{"type":"attack_read","time":754}
```

The LLM has read of an attack that began at that game second. The widget writes into the game's log how long that took.

### Updates, widget to server

```json
{"type":"update","reason":"schedule","summary":{},"events":[],"dropped_events":0}
```

`reason` is `schedule` or `event`. `summary` is the `get_summary` result. `events` holds everything since the previous
update, oldest first, capped at 200; `dropped_events` counts what the cap discarded.

The update with `game_start` also has `opening`, so that the LLM can give its first orders without asking anything:
`builders` (each `unit_id`, `name`, `x`, `z`, `build_options`), `metal_spots` (the 8 nearest free ones, as `[x, z]`, absent where
metal is everywhere and `metal_map` is true), `wind_min`, `wind_max`, and `planned` when the game gave a [planned opening](#the-planned-opening). The server leaves it out for a helper.

An update is sent when `interval_seconds` of game time have passed, or when an event named in `wake_on` happens and
`min_gap_seconds` have passed since the last update. The first `under_attack` or `unit_destroyed` of a fight does not wait for that gap. A fight ends after 30 seconds without a hit within
700 elmos. `game_start` does not wait either, and neither does the `unit_idle` of a factory that was finished with nothing to make.
A client that gets its team in the first minute hears `game_start` then. A paused game sends none, except for `game_over`.

Every event has `event`, `frame`, and `time` (game seconds). Events in
the same area merge until they are sent, and `count` says how many there were.

| `event` | Further fields |
| --- | --- |
| `game_start` | |
| `game_over` | `won` (boolean) |
| `unit_finished` | `unit_id`, `name`, `x`, `z` |
| `unit_destroyed` | `unit_id`, `name`, `x`, `z`, `count`, `attackers`, `unknown_attacker`: one of the team's own. Left out for those that the team reclaimed, cancelled, left unfinished until they decayed, or replaced with an upgrade |
| `unit_idle` | `unit_id`, `name`, `x`, `z`: a builder or factory with an empty queue. Left out if it has orders again |
| `army_idle` | `unit_id`, `name`, `x`, `z`: an armed unit that moves has carried out all its orders. Once each time, and not for the player's own team. New units are held back until 4 stand together, or for 45 seconds. Left out if it has orders again |
| `factory_blocked` | `unit_id`, `name`, `x`, `z`, `blocked_by` (`unit_id`, `name`): a unit has stood in the factory for 10 seconds. Sent once for each such unit |
| `under_attack` | `x`, `z`, `count`, `names`, `attackers`, `unknown_attacker`: own units damaged near a point |
| `fight` | `since` (game second), `x`, `z` of the last hit, `metal_lost`, `metal_killed`, `lost` and `killed` (`{name: count}`, absent when empty), `unknown_attacker`, `advantage` and `enemies` (`{name: count}`) as they stand now: only while `micro_seconds` lasts, see [below](#a-fight-that-the-client-steers) |
| `commander_threatened` | `unit_id`, `name`, `x`, `z`, `health` (0 to 1) of the commander, and, unless it only loses health to something unseen, `enemies` (`{name: count}`), `enemy_metal`, `distance` to the nearest, `enemy_x`, `enemy_z` (their centre): see [below](#commanders-under-threat). Goes around `min_gap_seconds` |
| `fell_back` | `count`, `x`, `z`, `to_x`, `to_z`, `enemy` (`name`, `x`, `z`): units gave up on enemies that outrange them and keep away: see [Units in a fight](#units-in-a-fight). At most once in 30 seconds |
| `heavy_losses` | `group`, or `unit_ids` for units in no group, `x`, `z`, `lost` (0 to 1), `left` (`{name: count}`), `advantage`, `enemies` (`{name: count}`): see [Armies that lose](#armies-that-lose). Goes around `min_gap_seconds` |
| `outmatched` | `group`, `action` (`withdrew` or `held`), `count`, `x`, `z` of the fight, `advantage`, `enemies`, and for `withdrew` also `to_x`, `to_z`: what the standing order [`withdraw`](#groups-and-standing-orders) did. Goes around `min_gap_seconds` |
| `enemy_spotted` | `unit_id`, `name`, `x`, `z`, `count`: not one that was in sight less than 3 minutes before, and a building only once |
| `enemy_destroyed` | `unit_id`, `name`, `x`, `z`, `count`: only when the team could see it |
| `resource_low` | `resource`: `metal` or `energy` has run out. `wanted_by`: `{name: amount per second}` of the up to 4 types that want most of it, by what is built or what runs |
| `resource_full` | `resource`: storage is full and income is wasted |
| `metal_piling_up` | `metal`, `lacks`: for 20 seconds the team has had 30 seconds of income unspent, at least 500 metal, or 70% of a storage that holds less, and it does not fall. `lacks` is `energy` when that has run out, or else `factory_orders` when a factory is idle, or else `build_power`. Again every 2 minutes while it stays so. Not in the first 2 minutes, nor for the player's own team |
| `standing_order_fired` | `group`, `order` (its kind), `count`, `names`, `x`, `z`: units that a standing order set in motion, such as those that retreat or buildings to be replaced |
| `standing_order_ended` | `group`, `order`, `reason` |
| `group_empty` | `group`: its last unit is gone, and no factory feeds it. Its standing orders stay |
| `script_message` | `group`, `script`, `text`: what a script tells |
| `script_failed` | `group`, `script`, `error`, with the line: the script has stopped |
| `script_ended` | `group`, `script`, `problem` as in `list_scripts`: the script has reached its end |
| `missile_ready` | `unit_id`, `name`, `ready` (count): a unit has built a missile that is launched by order |
| `missile_launched` | `unit_id`, `name`, `target_x`, `target_z`, `ready` (those left) |
| `missile_result` | `unit_id`, `name`, `result` (`landed` or `intercepted`), `x`, `z` where it ended, `destroyed` (`{name: count}`, what the team saw it destroy) |
| `enemy_nuke_launched` | `count`. No place, as the game tells the player only of the launch. Goes around `min_gap_seconds`, like `game_start` and `missile_result` |
| `enemy_nuke_result` | `result`, `x`, `z`, `destroyed`: only when the team saw where it ended |

`attackers` lists up to 10 enemies that did it, each with `unit_id`, `name`, `x` and `z`, and is left out when there are
none. It names only those that the team sees at that moment, or remembers as buildings; one that is only on radar has
the name `unknown`. `unknown_attacker` tells of the others what a player could: by direction (`N`, `NE`, `E` and so on), where the
shots came from, and what they are, as in `NE plasma`, the least distance in elmos, which is how far the team sees that way. Of several in one direction it has the
longest. It is `true` when not even the direction is known. The kinds of shots are `laser`, `plasma`, `missile`, `vertical missile`, `lightning`, `flame`,
`gun`, `bomb`, `torpedo` and `disintegrator`; with any other the direction stands alone.

#### A fight that the client steers

While `micro_seconds` lasts, a fight takes one `fight` event in each update, in place of `under_attack`, `unit_destroyed` and
`enemy_destroyed`. It wakes nobody by itself, so it comes every 5 seconds, or sooner with other news. The first hits of a new fight are
still an `under_attack` that comes at once, and the `fight` events begin after it. An enemy counts for the nearest fight within
1500 elmos, whoever killed it. An unfinished unit counts for what was built of it. `advantage` is that of
[`compare_strength`](#comparing-strength), for the armed units of the team within 1500 elmos and all on its side within 1000. It is absent
when no known enemy there can hurt them. When the time is over, the last `fight` comes within 5 seconds.

The server shortens updates for the LLM: see its [README](../../server/README.md#updates).

Defaults: `interval_seconds` 60, `min_gap_seconds` 20, `wake_on` `game_start`, `game_over`, `under_attack`, `commander_threatened`, `fell_back`,
`heavy_losses`, `outmatched`, `unit_idle`, `army_idle`, `unit_destroyed`, `factory_blocked`, `metal_piling_up`, `standing_order_ended`, `group_empty`, and the script, missile and nuke events. An `under_attack` that hit only unarmed buildings and economy wakes from
its third hit on.

## Methods

Positions are `x` and `z` in elmos, from the north-west corner. `name` is a unit's internal name (`armcom`), and
`title` its display name. An omitted optional value is absent, never `null`. Lists that hit `limit` set `truncated`.
Positions are rounded to whole elmos,
and other non-integers to at most 2 decimals.

A unit has one `kind`: `factory`; `economy`, a building that makes energy or metal; `builder`, commanders and
construction turrets included; `combat`, anything else that is armed or moves; or `building`, the rest. Construction
turrets are never reported idle, because the gadget has those without orders help to build, repair and reclaim what is
in their reach. For the player's own team the game's widget does that, unless the player turned it off.

### Queries

| Method | Params | Result |
| --- | --- | --- |
| `get_summary` | | `frame`, `time`, `paused`, `speed`, `started`, `over`, `team_id`, `faction`, `metal` and `energy` (each `current`, `storage`, `income`, `expense`, `pull`), `own_units` (`{name: count}`), `under_construction` (count), `idle_builders`, `idle_factories` and `paused_factories`, which a `wait` order holds (unit ID lists), `visible_enemies` (`{name: count}`, with radar contacts under `unknown`), `remembered_enemies` (`{name: count}`, buildings seen earlier and not visible now), `enemy_groups` and `remembered_armies`, as [below](#enemy-groups), `lost_extractors` (`[x, z]` pairs under `free` and `enemy`, by who has the place now: the latest 20 finished extractors that the team lost and did not give up itself, without those it has again or a builder has queued), `wind`, `missiles` (`{name: count}` of those ready in the team's launchers and anti-nukes, absent without any), `demand`, as [below](#what-uses-metal-and-energy), which updates leave out |
| `get_guide` | | `win_condition` of this match, `guide` (text), `siege_ranges` (the team's own) and `enemy_defence_ranges` (each `{name: range}`, absent while the faction is unknown) |
| `get_map` | | `name`, `width`, `height`, `min_ground`, `max_ground`, `water` (boolean), `wind_min`, `wind_max`, `tidal`, `start_position` (`x`, `z`), `metal_map` (true where metal is everywhere, and `metal_spots` is empty), `metal_spots` and `geo_spots` (each `[x, z]` pairs under `free`, `own`, `ally` or `enemy`, by who holds the spot, a remembered enemy building included; an empty one is absent), `reach`, as [below](#reach) |
| `get_overview` | | `cell` (elmos), `terrain` and `enemies`, as [below](#the-overview) |
| `get_path` | `unit_id` (own), `x`, `z` | `reachable`, `length` (elmos), `seconds` at full speed, `waypoints` (up to 6 `[x, z]`, the last where the path ends, which is short of `x`, `z` when that is not reachable), `guns` and `troops` (each `{name: count}`), the known enemies that can fire at the unit on the way, as [below](#dangers-on-the-way), `unseen` (0 to 1, the share of the way that the team does not see now, absent when it sees all). Only `reachable` when no path was found. Aircraft fly straight |
| `compare_strength` | `x`, `z`, `radius` (default 1000, max 5000), `group` or `unit_ids` (without both: all armed mobile units of the team, without builders) | `yours` and `enemy` (each `units` as `{name: count}`, `metal`, `range`, the longest, and for `enemy` with construction turrets `repair_turrets` and `repair_per_second`), `advantage`, `at_best` (absent unless the place is badly scouted), `scouted` (0 to 1), `warning` (absent without a reason for one), as [below](#comparing-strength) |
| `list_teams` | | `teams`: `team_id`, `ally_team_id`, `relation` (`self`, `ally`, `enemy`), `faction`, `is_ai`, `dead`, `name` |
| `list_units` | `scope` (`own`, `ally`, `enemy`; default `own`), `kind` (`builder`, `factory`, `combat`, `building`, `economy`), `name`, `x`, `z`, `radius`, `detail` (`areas`, `ids`, `units`; default `areas`), `limit` (of areas or units; default 100, max 500) | `areas` or `units`, as [below](#lists-of-units); `total` (units), `truncated` |
| `get_unit` | `unit_id` | A row of `units` plus `title`, `max_health`, `orders` (`command`, target or position), `build_options` (names), `fire_state`, `move_state`, `repeat`, `priority` (absent when normal), `missiles`, as far as the team may see |
| `get_unit_type` | `name` | `name`, `title`, `description`, `metal_cost`, `energy_cost`, `build_time`, `health`, `speed`, `sight`, `radar`, `build_power`, `build_range`, `metal_make`, `energy_make`, `max_range`, `dps` (without D-guns and paralyzers), `targets_air` (boolean), `missile` (`metal_cost`, `energy_cost`, `seconds`, `limit`, `launch_with`, `anti_nuke_range`), `kind`, `tech_level`, `footprint` (`x`, `z`), `build_options` |
| `list_build_options` | `unit_id` | `options`: `name`, `title`, `kind`, `metal_cost`, `energy_cost`, `tech_level` |
| `find_build_position` | `name`, `x`, `z`, `radius` (default 600, max 2000), `facing` (0 to 3, default 0) | `x`, `z`, `facing` of the nearest legal position that overlaps no building your builders have queued. Extractors go to the nearest free spot. The error says why there is none: for the 3 nearest spots, who has them queued, what stands there, or that the builders cannot get there |
| `list_groups` | `group` | `groups`, as [below](#groups-and-standing-orders); only the named one, with unit IDs, when `group` is given |
| `list_scripts` | `name` | With `name`: the `name`, `description` and `code` of that script. Without: `library`: `name`, `description`, `record` (`matches`, `won`, `lost`, `failed_runs`, `metal_destroyed`, `metal_lost`), missing if never used. `may_write` (boolean). `running`: `group`, `script`, `units` (how many it may command now), `seconds` since its start, `slowest_ms` in one frame, and `problem`, why its last failed order failed |
| `list_features` | `x`, `z`, `radius`, `detail` (`areas`, `features`; default `areas`), `limit` (of areas or features; default 50, max 500) | `areas`: `x`, `z` and `radius` of a circle around the features, `count`, `metal`, `energy`, `wrecks` (`{name: count}` of the units that can be resurrected). Or `features`: `feature_id`, `name`, `x`, `z`, `metal`, `energy`, `resurrectable` (unit name). `total` (features), `truncated` |

#### Reach

`reach` in `get_map` lists the types of builders that cannot get to every free or enemy spot, so that nobody sends a bot to an
island. It has the types that the team owns, and those from factories that it owns or can build now. Each row has the `builders`
that miss the same spots, and either these, as `cannot_reach`, or the spots that they do get to, as `reaches_only`, whichever is
shorter. The types that the team does not have yet are taken to start from their factory, or from the builder that would build it if it
stands on land; `unknown` is `true` for those that get nowhere from there, such as ships. `reach` is absent when all get everywhere, and in Zero-K without the mod option `luapathrequest`.

The engine's path finder decides: a path that ends further from the spot than the builder can build does not lead there. Between
spots that bots reached and those they did not there was a wide gap on the maps tried: at most 40 elmos off, or at least 496.
A `build` order goes to the nearest place that at least one of its builders reaches, and fails when there is none. The standing
orders `claim_metal` and `rebuild` leave a builder out where it cannot go. A builder that is carried elsewhere counts from where
it is at that moment.

#### What uses metal and energy

`demand` has up to 8 rows, those with the largest share of either resource first. A row is a type under construction (`builds`)
or a type of unit that uses resources itself (`runs`), such as converters, radars, or a builder that repairs. It has `metal` and `energy` per second,
each absent at 0, `count` (of the sites or units, absent at 1), and for `builds` the `builders` (up to 12 unit IDs), and their
`priority` unless it is normal. Construction counts at full speed, also while it stalls or waits for others, so
the rows can add up to more than `pull`. What runs counts with what it uses now. Factories and builders that wait are left out.

#### The strategy guide

An LLM reads `get_guide` once, but keeps it in its context for the whole match, so the result stays under 3600 characters
(about 900 tokens). Names of units are those of the team's own faction. How the match is won, unit ranges and the advice on
wind come from the running game.

The rest is in `guide.lua`. It rests on the game's unit files and on the official guides to
[starting](https://www.beyondallreason.info/guide/how-to-start-manage-your-economy),
[economy](https://www.beyondallreason.info/guide/in-depth-look-at-economy),
[advanced mechanics](https://www.beyondallreason.info/guide/important-knowledge-on-advanced-mechanics) and
[air](https://www.beyondallreason.info/guide/basics-of-air-warfare). The targets by time are approximate. The one for 10
minutes is the official guide's condition for tech 2; the timing of strong players and the one for 20 minutes come from a
[community playbook](https://bar-for-new-players.pages.dev/standard-playbook.html). The ones for 5 and 30 minutes are
estimates without a source.

### Orders

| Method | Params | Result |
| --- | --- | --- |
| `give_orders` | `orders`, a list of up to 100 | `results`, one per order in the same sequence: `ok`, `units` (count), `error`, `skipped`, the IDs that are dead or not the team's, `retreating`, how many of a `group` were left out, `places` of a `build` order, the `[x, z]` of each building, and `cannot_reach`, the builders that were left out of it because they have no way there. `resumed` has the IDs of those that stood there [unfinished](#unfinished-buildings), and `abandoned` the buildings that the order leaves so. `kept_back` lists the units that `stay_within` turns back before they get there. `route` tells of [dangers on the way, and the way around them](#dangers-on-the-way). `evading` lists the units that run from enemies by `evade`, and carry the order out after that. `returns_to` names the groups whose script or standing order has the units back [after the order](#groups-and-standing-orders), and `taken_from` those that do not, because `patrol` and `guard` never end |
| `plan_opening` | `steps`, a list of up to 20: `name`, `count`, `dx`, `dz` (elmos from the builder, default 0), `then_produce` | `steps` (count). Refused after the first minute. See [below](#the-planned-opening) |
| `set_group` | `group`, `add`, `remove`, `join_from`, `join_kind`, `retreat`, `attack_when_gathered`, `defend`, `scout`, `avoid_guns`, `stay_within`, `balance_economy`, `rebuild`, `claim_metal`, `reclaim`, `cancel`, `disband` | The group, as [below](#groups-and-standing-orders), and `skipped` for the IDs in `add` that are dead or not the team's |
| `run_script` | `group`, `name`, `code` (Lua, up to 16000 characters; without it, the script `name` of the library runs), `description`, `args` (an object) | `group`, `script`, `not_saved` (why, if the library could not keep it), `state` (`running` or `ended`), `problem`. An error, with the line, when the script fails before its first pause. See [below](#scripts) |
| `stop_script` | `group` | `group`, `state` (`stopped`) |
| `set_updates` | `interval_seconds` (5 to 600), `min_gap_seconds` (1 to 120), `wake_on` (event names), `micro_seconds` (0 to 300: for that long, an interval of 5 and a gap of 1, and [`fight` events](#a-fight-that-the-client-steers), then as before); each optional | The settings now in force |
| `set_game_speed` | `speed` (0.1 to 20), `paused` (boolean); each optional | `requested`, the params as applied. Refused while more than one client has a team, or the client plays another team than the local player's while that player is in the game |
| `save_lessons` | `add`, a list of `text` (up to 240 characters) and `replaces` (an ID), and `remove`, a list of IDs; one of the two at least | `saved`, the IDs of those in `add`, and `room_for`, how many more there is room for. An error, with nothing changed, when one of them can't be done. See [below](#lessons) |

An order is `{"unit_ids": [..], "command": "..", "queue": false}` plus the fields its command needs. `group`, a name,
can stand in place of `unit_ids`. `queue: true`
appends to the queue; otherwise the order replaces it. As in the game, queueing an order the unit already has cancels
that order. `finish_first: true` replaces the queue too, but the units first finish the building that they are at. Units that are dead or not the team's are skipped, and the order fails only when no other is left.
`commit: true` in a `move`, `fight` or `attack` means that units go through with it: until they have carried it out they do not
[fall back](#units-in-a-fight), and `withdraw`, `retreat` and `avoid_guns` leave them alone, also when the group withdraws at that moment.

| `command` | Fields |
| --- | --- |
| `move`, `fight`, `patrol` | `x`, `z`. `move` and `fight` take `together` (default false): see [Arriving together](#arriving-together) |
| `attack` | `target_id`, or `x`, `z`. A target out of sight is fine: see [Targets out of sight](#targets-out-of-sight) |
| `guard`, `load`, `capture` | `target_id` |
| `repair` | `target_id`, or `x`, `z`, `radius` |
| `reclaim` | `target_id`, `feature_id`, or `x`, `z`, `radius`. `flee` (default false): see [below](#builders-that-flee) |
| `resurrect` | `feature_id`, or `x`, `z`, `radius` |
| `unload` | `x`, `z`, `radius` (default 100) |
| `build` | `name`, `x`, `z`, `facing` (default 0), `count` (default 1, max 20), `radius` (default 600, max 2000). Each building goes to the nearest legal place within `radius`, as `find_build_position` gives it, but an extractor to the spot with the shortest way for the first of the builders from `x`, `z`, and first to [what stands unfinished](#unfinished-buildings). With `count` the units build one after another, and fewer when no more fit. A factory takes `then_produce`, a list of 1 to 20 `{"name", "count"}` (`count` default 1, max 100), which goes into its queue as soon as it is finished |
| `produce` | `name`, `count` (default 1, max 100), `first` (default false): factories. Appended, or with `first` put behind the unit under construction and made once |
| `dgun` | `target_id`, or `x`, `z`. Refused for units without such a weapon |
| `stockpile` | `count`, from 0 to the limit of the unit type: how many missiles each unit keeps. As a state, it leaves the queue alone |
| `stop` | A factory clears its production queue, and finishes the unit under construction |
| `wait` | `enabled` (default true): false carries on. As a state, it leaves the queue alone |
| `self_destruct` | Given again, it cancels the countdown |
| `fire_state` | `state`: `hold_fire`, `return_fire`, `fire_at_will` |
| `move_state` | `state`: `hold_position`, `maneuver`, `roam` |
| `repeat`, `on_off`, `cloak` | `enabled` (boolean) |
| `priority` | `state`: `low`, `normal`, and in Zero-K `high`. Units that build nothing are left out. See [below](#priorities) |

### Unfinished buildings

An order that replaces the queue takes the units off the building under construction, which then decays. When no other
builder of the team is at it, on its way to it or told to `repair` it in the same call, the result has it in `abandoned`: `unit_id`,
`name` and `build_progress` (0 to 1). `repair` with that ID as `target_id` finishes it. With `finish_first` it does not come to
that. Units in a factory are not meant: the factory goes on with them.

A `build` order goes on with a building of the same type that the team began, when nobody else is at it or on the way to
it, and one of the builders gets there. It must stand within 300 elmos of the place, or for an extractor within `radius`.
When there is no other place within `radius`, any unfinished one of the type there will do, also with a builder at it.
`places` then has where it stands, and `resumed` its ID.

The server returns a result with `abandoned` or `kept_back` at once, even with `then_wait`, because the building is lost soon. It
does the same with a `route` that has `enemies` or `stops_at`.

### Targets out of sight

An `attack` on a `target_id` goes on when the target is neither in sight nor on radar, and may be given then, for any enemy that the team
remembers. The units go to where it was last known, and attack it once anyone on the team finds it again. At a building they shoot
where it stands, as soon as that is in reach, for a minute at most when nobody sees it. When they get there and the target is gone, the
order ends, and they go on with their queue. They do not look further.

The result of an order for such a target has `last_seen`: `x`, `z` and `seconds_ago`. Armed units are remembered for 5 minutes, others
for 15 seconds, and buildings until the team sees that they are gone.

### Dangers on the way

`get_path` and the `route` of an order count these enemies, when the way comes within their reach:

| | Counts for ground units and ships | Counts for aircraft |
| --- | --- | --- |
| Buildings that the team sees or remembers: `guns` | Those that hit ground units, by their range | Anti-air, by its range |
| Armed units that it sees, has on radar, or saw in the last 2 minutes: `troops` | The same, by their range and 300 elmos, because they come nearer. A moving dot on radar counts as `unknown`, with 800 elmos | The same with anti-air |

Many lasers may fire at aircraft and do almost no damage to them. A gun counts as anti-air when it hits only aircraft, or does at
least half its usual damage to them. In Zero-K most lasers do, so they count. A `get_path` in a script has no `troops`.

The path finder of the engine knows nothing of enemies. So with `move`, `build`, `repair`, `reclaim`, `resurrect`, `capture`, `load` and
`unload`, the bridge looks for a way around them when they would win against the units or come close to it, and puts moves to up to 9
places on it in front of the order. This is how it picks the way:

- On a grid of 192 elmos, it takes the cheapest way over terrain that the units can pass. Ground that enemies reach counts 7 times its length
  for one enemy, and up to 25 times for four or more. The engine then finds the path between the places.
- The detour must leave at most half of the danger, and be at most 2.5 times as long as the shortest way, and 1500 elmos more. Otherwise the units
  go the shortest way, and the result warns. They also do with `shortest`, or when `stay_within` forbids a place on the detour.
- It is found once, when the order is given. Units do not turn off for enemies that show up later; `evade`, `avoid_guns` and `withdraw` are for that.
- One call looks for at most 5 detours, which take 2 to 3 ms each on a map of 12288 by 12288 elmos.

`get_path` shows the same way as `detour`, with a `length`, `seconds`, `waypoints`, `guns`, `troops` and `unseen` of its own. The orders of scripts
and standing orders take no detours, except for `evade`.

`fight`, `attack`, `patrol` and `guard` go the shortest way, and have no `route`.

An order goes ahead whatever is on its way. Its result has `route` when one of these holds:

- The units go around enemies. `avoids` is `{name: count}` of those, and `shortest` the length of the shortest way.
- The enemies on the way would win or come close to it: the `advantage` of all units of the order over all of these enemies
  together, as in [`compare_strength`](#comparing-strength), is below 1.5. These are the ones left after a detour. For builders, those do not count that reach only the last bit of the way, where they already build. It is 0 for unarmed units. `enemies` is `{name: count}`, and `danger_at` is
  the `[x, z]` where the way first comes within their reach. Those that already reach the units at the start are left out, because leaving may be the point.
- A `move` ends more than 256 elmos from the place, because it leads no nearer: `stops_at` is that `[x, z]`.
- The way of a `move` is at least twice as long as the straight line, and 1000 elmos longer.

`length` and `direct` are always there. With `queue`, the way starts where the queue ends. Units of one order that start apart, or move
in different ways, have a way each: up to 3 are looked at, those with the most metal first, and `route` has the worst, with `unit_ids`
when it is not for all of them. Units worth less than 100 metal together get no warning, because those are scouts. One call measures at most 20 paths. Orders of
scripts get none. Neither do ground units where path finding is switched off, as in Zero-K without the mod option `luapathrequest`.

### Builders that flee

A `reclaim` with `flee` has mobile builders run when an armed enemy can fire at them within about 10 seconds, or has hit them. For aircraft only
anti-air counts. They go to the nearest turret or factory of the team that is out of danger and nearer to them than to the enemy, or else straight
away from the enemy. A place outside `stay_within` will not do, and without any place they stay at work. They keep their orders, and go back 15 seconds after
the last danger to them or to where they fled from. When that has not come after 90 seconds, such as in the reach of a turret, their reclaim orders end, so
that they become idle and the client hears of it.

It holds for all `reclaim` orders in the queue, until an order replaces the queue. The standing order `reclaim` does not have it.

### Priorities

When metal or energy runs short, the game slows all construction down alike. Builders, construction turrets and factories with
low priority then get only what the others leave. The game keeps the priority of a unit until another is given. In Beyond
All Reason, normal is the highest, which the game's own button calls high. In Zero-K, a building under construction has a priority too, which goes
before that of its builders, and what a factory makes gets the factory's.

### Missiles

Some units build missiles one by one and keep them: nukes, EMP and Juno missiles, and anti-nuke rockets. The game keeps
building them up to a number wanted, which starts at the unit's limit and which `stockpile` changes. `missiles` of
`get_unit` has `ready`, `wanted`, `limit`, `progress` of the next one (0 to 1) and `launch_with`, the command that launches
one: `attack` for a silo, `dgun` for a unit that has other guns too, absent when none is needed. Drones are left out.

An order to launch waits until a missile is ready. Its result has `launch`: `ready`, `next_progress` when none is, and for
a nuke `covered_by`, `{name: count}` of the enemy anti-nukes that the team sees or remembers within reach of the target.

An anti-nuke shows in the end of the missile: one that ends more than 200 elmos over the ground was intercepted.

### The overview

`terrain` and `enemies` are grids: a list of rows from north to south, each a string with one character per cell from west
to east. A cell is a square of `cell` elmos, which gives at most 16 along the map's longer side.

| Grid | Character | Meaning |
| --- | --- | --- |
| `terrain` | `.` | Mostly ground that tanks can cross |
| | `^` | Mostly too steep for tanks. Bots and all-terrain units may still get through |
| | `~` | Mostly too deep for them |
| `enemies` | `1` to `9` | This many known enemy buildings can hit the cell's centre, or stand in the cell and are armed; 9 stands for more too |
| | `b` | Unarmed enemy buildings |
| | `.` | None known |

`enemies` holds the buildings that the team sees or remembers, and is absent when there are none. Buildings that hit only
aircraft, or whose weapon must be stocked, such as a missile silo, count as unarmed. The path comes from the game's own path
finder, as for a player's order.

### Enemy groups

`enemy_groups` has the armed enemies that can move and that the team sees or has on radar, gathered within about 1000 elmos,
up to 8 groups with the most metal first. It is brought up to date once a second.

| Field | Meaning |
| --- | --- |
| `x`, `z` | The centre, to the nearest 50 elmos |
| `units` | `{name: count}`. `unknown` counts dots on radar, and only those that move, because one that stands may be a building |
| `metal` | What the known ones cost together, as a measure of strength |
| `heading`, `speed` | `N`, `NE`, `E` and so on, and elmos per second, over the last 5 to 10 seconds. Left out for a group that stands, or has just come into sight |

`remembered_armies` has the same for armed units that the team saw in the last 5 minutes and that are now neither in sight nor
known on its radar, up to 5 groups. Place, heading and speed are those when they were last seen, and `last_seen` is that game second, for the
latest of them. It holds only what a player could remember: a unit stays in it when it dies out of sight, and nothing says that a
new dot on radar is one of them.

### Comparing strength

The enemy side has the armed enemies within `radius` of the place that the team sees or has on radar, the buildings there that
it remembers, and those further away whose guns reach the place. An army that went out of sight in the last 2 minutes counts where it was
seen, unless the team now sees that place without it. Each dot on radar counts as the average armed enemy unit that the team saw in the
last 5 minutes, or as the average of the team's own units when it saw none, also in `metal`. As many dots as remembered units
are taken to be those. Dots that stand still count too, although they may be harmless buildings. When at least half of the
enemies are dots, `warning` says so.

`scouted` is the share of the area that the team has had in sight or on radar lately. What it saw in the last 20 seconds counts in full, and
then less and less, until it counts for nothing after 2 minutes. Below 0.9, `advantage` allows for an army that stands there unseen, and
`at_best` is what it would be without one. The enemy is taken to have mobile units worth as much as all of the team's, or as those that
the team saw in the last 5 minutes when these are worth more. What is known to be at the place, or seen elsewhere now, is taken off,
and the rest counts times the share that was not scouted. It is a caution and no estimate: for a small raid on an outlying extractor the truth is
mostly near `at_best`. `withdraw`, `heavy_losses` and the standing orders that attack go on counting known enemies only.

`advantage` is the team's power divided by the enemy's, up to 100, and absent when no known enemy there can hurt the units. The power
of a side is its health times its damage per second against the other side, since twice as many units last twice as long and do twice
the damage meanwhile. The ratio of the ranges, at most 2, comes on top: to the third power, or to the first when
the side with the longer range is mostly turrets.

That rule was fitted to fights in the engine between units of one type on each side, most of them early ones, in both games. In
those, whoever had an advantage of 1.5 or more won. It knows nothing of terrain, area damage, D-guns, shields or how well units
are steered.

Construction turrets count when they have one of the enemies there in reach, also those that are only remembered. `enemy` then has `repair_turrets`,
how many they are, and `repair_per_second`, the health they restore together to an average one of these units. That much is taken off the damage
of the other side, down to a fifth of it. In test fights of 8 tanks against 3 heavy laser towers, the tanks won all five without construction turrets
(`advantage` 0.8), and two of five with 6 of them (0.5). Builders that move are left out, and so is what turrets of the team repair.

### Armies that lose

`heavy_losses` comes within a second when an army has lost a quarter of its value in one fight, and again at each further quarter. The
value of a unit is its metal cost times the health it has left, so damage counts before units die. An army is a group of the
client, wherever its units are, or armed units in no group within 1000 elmos of each other. Those worth less than 400 metal are left out, and so
are commanders. A fight ends after 30 seconds without a loss. `advantage` is that of [comparing strength](#comparing-strength) for those left
near the place, with all on their side who are there. Dots that stand still, and turrets that do not reach the place, do not count in it.

### Commanders under threat

`commander_threatened` comes when enemies worth 400 metal or more could have one of the team's commanders in range within 15
seconds, before they fire. For a damaged commander less is enough, in proportion to its health. A moving dot on radar
counts as 100 metal within 1000 elmos. There is no warning while the team's other armed units within 800 elmos are worth
more than twice as much, nor for enemies that move away and are out of range. It also comes when a commander loses health
below half, whoever does it.

The same commander is reported again once the enemies are worth twice as much, or after 15 seconds without a threat.

### Lists of units

By default `list_units` gathers units within about 1000 elmos into areas, the largest first, or the nearest first when
`x`, `z` and `radius` are given:

| Field of an area | Meaning |
| --- | --- |
| `x`, `z` | The centre of its units |
| `units` | `{name: count}`, with radar contacts under `unknown`. Own factories and mobile units have a list of unit IDs instead of the count, and with `detail` `ids` every unit does |
| `orders` | `{order: count}` for own finished factories and mobile units, `none` included |
| `unfinished` | `{name: count}` of the units under construction, which `units` includes |
| `health` | The mean, 0 to 1, left out when it rounds to 1 |
| `remembered` | Like `units`, for the enemy buildings that the team saw earlier and cannot see now |

`remembered_armed`, next to `areas`, is `{name: {max_range, places}}` for the armed ones of those buildings. Each place
is `[x, z, last_seen]`, the last in game seconds.

With `detail` `units`, each unit is a row in `units`: `unit_id`, `name`, `team_id` (left out for own units), `x`, `z`,
`health` (0 to 1, left out at full health), `build_progress` when unfinished, and `order` (current command, own units
only). An enemy known only from radar has `radar: true` and no `name`. A remembered building has `unit_id`, `name`, `x`,
`z`, `max_range` when it is armed, and `last_seen`.

A remembered building stays listed until the team sees its place without it, so it may have been destroyed. The memory
begins when a client first gets the team.

#### The planned opening

The game gives the orders of `plan_opening` in the first frame in which the team has a builder and the metal spots are known, unless that
builder has orders by then. `planned` in the `opening` of `game_start` has `done`, how many went through, and `problems`. The client names units of
any faction, and gets those of its own: the ones with the same name after the prefix, or the counterparts in `planned_opening.lua`.

An LLM has no team before the match, but time to think. So the server takes the plan in the lobby, keeps it for all later matches, and sends it
with each new `seat` that is `starting`.

### Units without orders

An LLM needs many seconds to answer, so units that have carried out their orders do something useful by themselves
meanwhile. This is in `idle_units.lua`, and it leaves the player's own team alone.

- A builder helps the nearest factory at work within 1500 elmos, or else the nearest builder at work, 3 seconds after it
  has run out of orders.
- When an enemy that moves on the ground hits something of the team, armed units without orders within 1500 elmos of both
  fight it, or go to what was hit when they cannot see by whom, and go back 10 seconds after the last hit, or once
  an enemy has drawn them more than 1500 elmos away. They stay when the enemies there are worth more than 1.5
  times their metal, and so do units told to hold their position.

They still count as idle: `unit_idle`, `army_idle` and `idle_builders` name them, and standing orders use them. Any order
replaces what they do, also one put behind it with `queue`. Units that wait where a standing order or a script wants them
do none of this.

### Units in a fight

An LLM can't steer units several times a second, so `combat_micro.lua` does it, three times a second, for armed ground units and
ships that carry out a `fight` order. That includes the orders of standing orders and of idle units. It leaves alone `move`,
`attack` and `patrol`, units of a scripted group, units told to hold their fire, and the player's own team. In Zero-K it does nothing,
because the game's own unit AI steers units.

- A unit whose range is at least 1.1 times that of the nearest armed enemy steps back when that enemy comes within 85% of
  its range. Most units fire while they do. One that is much slower than the enemy stays, as it would only turn its back.
- Units share targets: each takes the enemy in range that dies soonest for the damage it does, and leaves out those
  that the others are about to kill. This uses the game's "set target".
- A unit below 35% of its health pulls back once, until no enemy reaches it, so that the enemies pick another.
- Units that for 3 seconds face an enemy of longer range, don't get closer to it, and lose 1.5 times the metal they destroy
  fall back to the nearest turret or factory within 4000 elmos that is not towards the enemy, or else 900 elmos away. Their
  `fight` ends, `fell_back` says so, and nothing but an order of the client sends them off again for 15 seconds.

Units told to hold their position do not step or fall back, unless that is what their type does by default, as for most rocket bots
and artillery.

Measured in engine 2026.09.03 on flat ground, nine fights each, of equal metal unless noted. The enemy has the same `fight`
order without this:

| Without | With | Fights won with it | Won by the same army without it |
| --- | --- | --- | --- |
| 7 Hammers (range 380) | 8 Rocketeers (range 475) | 9 | 0 |
| 8 Rocketeers | 7 Hammers | 9, with 98% of its metal left | 9, with 76% |
| 10 Rocketeers | 10 Rocketeers | 9 | 4 |
| 8 Stouts | 8 Stouts | 9 | 6 |
| 8 Pawns, 6 Rocketeers, 4 Hammers | the same | 7, 1 undecided | 6 |
| 12 Pawns | 12 Pawns | 7 | 6 |
| 10 Hammers | 10 Hammers | 3 | 3 |
| 10 Hammers | 5 Warriors | 4, 4 undecided | 4 |
| 14 Blitzes | 7 Stouts | 5 | 7 |
| 7 Stouts | 14 Blitzes | 5, 2 undecided | 0 |
| 17 Pawns or 15 Blitzes | 8 Rocketeers or 12 Shellshockers | 0 | 0 |

So it does not help against fast units that get close, and Stouts win less often against Blitzes with it. When 8 Rocketeers kite, 7 Hammers
that follow them lose all their metal and the fight; with this they keep 79% after 70 seconds, or 49% next to two light
turrets, which the Rocketeers then attack. Four Wolverines that shell 8 Thuds with a `defend` order of radius 300 were all destroyed
in 4 of 5 tries, and before that in none of 4. It took at most 1 ms a frame on average with 120 units on each side.

### Arriving together

Units each go at their own speed, so the fast ones of an attack die before the slow ones are there. With `together`, and in
`attack_when_gathered` unless told otherwise, all of them go as fast as the slowest. Those who are ahead of the middle by more
than half the room that the group takes when it gathers go at half that speed, and those as far behind go as fast as they can. A
unit more than 1500 elmos from the middle does not hold up the others. Aircraft fly at their own speed.

Once one of the units has an armed enemy within its range and 200 elmos, all fight at their own speed, until 4 seconds after none has. With
`queue`, several such orders behind one another are one march. Units stay slow for 5 seconds at most once the client is gone.

Measured in engine 2026.09.03 on flat ground. 3 Fatboys, 8 Stouts and 12 Blitzes `fight` their way over 5500 elmos to enemies
who stand there. They won all of these, with so many of the 23 units left:

| Enemy | Without it | With it |
| --- | --- | --- |
| 14 Brutes, 4 Guards | 3, 3, 3, 3 | 10, 9, 10, 9 |
| 22 Brutes, 6 Guards | 3, 3, 3 | 5, 7, 4 |
| 20 Thugs, 10 Aggravators, 2 Wardens | 3, 3, 3 | 9, 12, 10 |

### Groups and standing orders

An LLM takes many seconds for each step, so it leaves to the game what must happen at once. It names a group of its
units and gives the group standing orders, which the gadget carries out about once a second. They act for the client's
team only, know only what that team can see, and give orders as `give_orders` does. Each file in `standing_orders/`
has one kind:

| Standing order | Fields | What the group does |
| --- | --- | --- |
| `retreat` | `x`, `z`, `below` (default 0.3), `until` (default 0.9) | A member whose health falls under `below` moves to the place, and rejoins the others at `until` |
| `withdraw` | `x`, `z`, `below` (default 0.7) | All members go to the place together when their `advantage` stays below `below` for two looks, of which it takes three a second, over the enemies within 1500 elmos of the member that is nearest to one. It looks once an enemy army is within 1200 elmos, or a turret within 200 of its range, so mostly before the first shot. Members then stand by until 80% are there. `attack_when_gathered` and `defend` send the group to no fight with less than 1.25 times `below`. `outmatched` tells of both |
| `evade` | `x`, `z` (optional), `cloak` (default true) | A member runs from enemies that can have it in range within 15 seconds and are [too strong for it](#evading), to the place, or else to the nearest safe turret or factory. It cloaks when the energy allows. After 15 seconds of calm it goes on with its orders |
| `attack_when_gathered` | `count`, `x`, `z`, `target_x`, `target_z`, `repeat` (default false), `together` (default true), `commit` (default false) | The members gather. Once `count` are there, all of these fight their way to the target, at the [pace of the slowest](#arriving-together). With `commit`, nothing calls them off then. Ends then, unless it repeats |
| `defend` | `x`, `z`, `radius` (max 5000), `help_radius`, `strict` (default false) | The members wait at the place, and fight visible enemies within the radius. When something that moves on the ground hits the team from up to 1500 elmos further out, they go after it, unless the enemies there are worth more than 1.5 times their metal. With `help_radius`, they also go to a constructor or commander of the team that an enemy hits within that distance of the place. Of several such groups the nearest goes. With `strict`, members do none of this, and turn back as soon as they are outside the radius. They don't fall back from enemies that outrange them either, so artillery can shell them unanswered |
| `scout` | `x`, `z`, `radius` (all three left out: the whole map), `every` (30 to 3600 seconds, default 120) | Each member goes to the nearest place that was out of sight for that long and that no other goes to, and home when none is left. Where a scout is lost, none goes for 5 minutes |
| `avoid_guns` | `min_range` (default 800, max 2500) | Members that do not fly stop 150 elmos before the reach of a known enemy defence with at least that range, and wait where they last were safe. Guns that reach further than 2500 are ignored, because they reach most of the map |
| `stay_within` | `x`, `z`, `radius` | Members that leave the area are sent back to just inside it, whatever took them out |
| `balance_economy` | `x`, `z`, `radius` (max 2000), `power` and `build_power` (buildings; at least one), `limit` (default 10, max 100) | Idle builders put up `power` when energy would run out within 30 seconds, and `build_power` when metal is above 60% of storage and rising. One building at a time, with all of them on it. Ends at the limit, or when no place is left |
| `rebuild` | `unit_ids` (buildings) | Idle builders replace these buildings when they are destroyed. Given again, it adds buildings |
| `claim_metal` | `name` (an extractor), `x`, `z`, `radius`, `turret` (an armed building, optional) | Each idle builder puts an extractor on the free metal spot within the radius to which it has the shortest way, and then the `turret` beside it, on the side away from the team's start, unless one stands within 300 elmos of the spot. Where an enemy killed a builder of the team, spots within 800 elmos, and the one that it was going to, are left out for 3 minutes. Given again, it forgets that |
| `reclaim` | `x`, `z`, `radius` | Idle builders reclaim features with metal within the radius, up to 5 in a trip, unless the metal storage is almost full |

A group has one standing order of each kind, and only one of `defend`, `attack_when_gathered` and `scout`, none of which goes with `stay_within`. Builders look
for work in the order `balance_economy`, `rebuild`, `claim_metal`, `reclaim`. `cancel` takes a list
of kinds. A unit is in one group at most, and adding it to another moves it. `join_from` lists factories whose new units
of `join_kind` (`combat`, the default, or `builder`) join by themselves. A call with an error changes nothing.

Who goes first:

- A direct order, from the client or from a person who shares the team, wins over standing orders until the unit has
  carried it out. Once it has been idle for 5 seconds, or 30 after an order from a person, it gathers, defends or scouts
  again, and goes on retreating if it was. `add`, or a new standing order, has it back at once, and `remove` keeps it
  where it is. Units on `patrol` or `guard` are never done. Setting a fire state or another state changes nothing here.
- `withdraw` goes before the client's direct orders, because these are often older than what the group has run into, but not before a person's. An
  order to the `group` fails while it withdraws. One by `unit_ids` goes ahead, and `withdraw` leaves these units alone until they have carried it out.
- `evade` goes before the client's direct orders too, which the unit keeps for later, but not before a person's.
- An order to a `group` leaves out the members that are retreating.
- An order with `commit` goes before all standing orders but `stay_within`.
- `avoid_guns` lets a client's `fight` or `attack` go ahead when it leads to a place within the gun's reach, and stops
  all else. A unit that carries out a person's order is left alone.
- `stay_within` turns back a unit with a direct order of the client too, and a script's, but not one with a person's order
  or one that retreats or withdraws. A unit inside may work on or shoot at what is outside. The other standing orders of the group, and
  units that find work for themselves, leave out what is outside.
- Builders stay away while armed enemies, or enemy defences seen earlier, reach the site.
- A building that the team removes on purpose is no longer rebuilt, and an upgrade takes the place of the old one.

#### Evading

Enemies are too strong when those near are worth at least 400 metal, less for a unit that is hurt or cheaper than that, and at least half of the
team's other armed units within 800 elmos. That is what makes `commander_threatened`, too. Any armed enemy is too strong for an unarmed unit. A unit with less
than half of its health also runs while it loses more.

The unit goes around other enemies on the way, and picks another place when enemies reach the first. Without any safe place it runs straight away from them.
Its orders stay in the queue. Enemies that went out of sight count where they were seen for 60 seconds. When some are still where the next order leads after 90 seconds, it drops them all, so that the client hears that it is idle.

It cloaks when the team has energy for 5 seconds of that and 30% of its storage beyond, and ends it when less than those 30% are left. A commander in BAR takes 100 energy a second standing
and 1000 moving, so early in a match it cloaks only once it is there, if at all.

#### Withdrawing in time

What `withdraw` saves depends on how early the team sees the enemy. Measured in engine 2026.09.03 on flat ground, one fight each and counted after 45 to 75 seconds, in which both sides
`fight` towards each other and the group's place is 2800 elmos behind the clash:

| Group | Enemy | Units left without it | With it |
| --- | --- | --- | --- |
| 12 Stouts | 7 Bulls, not seen before | 3 | 5 |
| 12 Stouts | 7 Bulls, on the team's radar | 4 | 9 |
| 12 Stouts | 7 Bulls, seen there a minute before | 0 | 12 |
| 16 Pawns | 14 Blitzes, which are as fast | 0 | 7 |

The advantage is too high while most of the enemies are still unseen, so an army without scouts or radar turns back late. A look took
3.4 ms on average, and 7 at most, with 120 units on each side.

Idle builders with such work are not reported idle, except for `claim_metal` when no spot is left to claim. Scouting
itself is not reported: what the scouts find comes as `enemy_spotted`.

Each group in the results has:

| Field | Meaning |
| --- | --- |
| `group` | Its name |
| `units` | `{name: count}`, or lists of unit IDs when `list_groups` names the group |
| `x`, `z`, `health` | The centre and the mean health of its units. `health` is 0 to 1, left out when it rounds to 1 |
| `spread`, `farthest` | Elmos from the centre within which four fifths of its units are, and to the last of them. Left out for a single unit |
| `orders` | `{order: count}`, `none` included |
| `join_from`, `join_kind` | Present when factories feed the group |
| `standing_orders` | By kind, the fields it was given and how far it is: `retreating` and `evading` (unit IDs), `withdrawing` (count), `gathered` and `on_the_way`, `defenders` and `fighting`, `buildings` (count) and `missing`, `under_way` with `open_spots`, `out_of_reach` (how many of those its builders cannot get to) and `deadly_spots` (left out because builders died there), `outside` (count), `wrecks_left` or `overdue` places, `guns` known and units `held`, `built` and `building`, and `waiting_for`, why nothing happens |
| `on_direct_orders` | How many units a direct order keeps from all this, or their IDs when `list_groups` names the group |

`script` is `true` while a script commands the group.

Groups belong to the client's seat. They last until the client leaves the team, and survive a reload of LuaUI and a
[saved game](#saved-games).

### Scripts

For what no standing order does, a client runs a script in Lua for one of its groups: one of the library, or its own. The description of
`run_script` in the server's `tools.py` tells the LLM what a script may call. Scripts last as long as groups do.

What keeps a script in bounds:

- It is a coroutine with an environment of its own, which has no files, engine, `require`, `loadstring`, metatables or
  `pcall`. Tables pass between it and the game as copies.
- It stops with an error after 500000 instructions or 16 MiB between two pauses. A debug hook counts them. It cannot
  interrupt a C function, so string patterns, `rep` and `table.concat` are missing, and text methods such as `("a"):rep`
  are replaced while a script runs.
- It pauses until the next frame when a call to the game ends more than 1 ms after its turn began. The scripts of all teams
  share 2 ms in a frame, and those left over go first in the next.
- It reads through the same queries as its client, within `CallAsTeam`, and orders only units of its group, at most 100
  orders a second. It sends its client at most 5 messages a minute.

A direct order wins over a script as it does over a standing order, and the script has the unit back in the same way. The
unit then gets the script's last order again, as one does that `add` names, with those queued behind it, because the script may have no reason to repeat
it. That is left out when one of them is no `move`, `fight`, `patrol`, `guard` or `attack` on a unit. While all units of
the group are away, on direct orders or retreating, the script pauses. `retreat`, `withdraw` and `evade` go on beside a script, and so do
`avoid_guns` and `stay_within`, which let the script have a unit back once it has turned round. A group with another standing order takes
no script, and a group with a script no other standing order.

The player can keep clients from writing scripts, with a button in the panel: the engine setting `MCPNewScripts`, 0 for no.
Scripts that run already go on, and those of the library can still be run.

The library keeps every script that a client runs, once its code compiles, with up to 60 of them; then the client's script
unused for longest makes room. A script has a record: the matches it ran in and how they ended, the metal in what its units
destroyed, as far as the team saw, and in the units it lost. The match and the lobby share the file, so each reads it anew
for every change. The player can edit, rename, delete and turn off scripts in the lobby, and do the last two in the panel.
A client cannot replace a script of the game or of the player, nor use one that is turned off.

The panel shows the scripts that run for the player's allies, not for enemies, and can stop them.

### Lessons

A chat forgets a match when the next one is played in another chat. So a client can keep short lessons, which every client
gets in its `seat`. The server asks for them in the update with `game_over`, except of a helper, which does only what the player asks.

Clients read up to 12, of up to 240 characters each, because they read them again at every step. When there is no room, a
client has to replace, merge or remove some, and the error shows it those there are. The player can edit, add, delete and turn off lessons in the
lobby, 40 at most with those turned off. A client cannot change those that the player wrote or edited, nor bring back one that is turned off.

The match and the lobby share the file, so each reads it anew for every change.

## Saved games

A client gets its team back in a saved game, because the codes and the options of the AIs are in the save. The engine also
saves the synced half of LuaRules and all rules params, but nothing of the unsynced half, where groups, standing orders,
scripts, remembered enemies and the settings of `set_updates` live. So the gadget writes these into private rules params of
the team, every 10 seconds and after each call that changes them. A saved game is at most that much behind.

After loading, the first client that gets the team gets all that back. Scripts begin again from their start, because a
running one cannot be saved, unless the player has turned them off since. Whoever changes the tables of groups, standing
orders or memories has to raise `KEPT_VERSION` in the gadget: what an older version saved is then left out.

## Text from the game

Player and map names come from other people. The server passes them on as data and tells the LLM so.
