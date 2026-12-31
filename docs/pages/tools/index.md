# The tools

An AI plays through these tools. You never call them yourself, but it helps to know what a chat can do, and what to ask for.

The description and the parameters of each tool are what the AI gets, taken from the
[server's code](https://github.com/cbishopvelti/mcpAI/blob/main/server/src/bar_mcp/tools.py) when this site is built. "You" in
them is the AI. The examples are from a match of Beyond All Reason on the map Supreme Isthmus, with the longer ones cut.

| Tool | What it is for |
| --- | --- |
| **[Joining and updates](updates.md)** | |
| [`join`](updates.md#join) | Take the team of a code |
| [`wait_for_update`](updates.md#wait_for_update) | Wait until something happens |
| [`set_updates`](updates.md#set_updates) | Choose when updates come |
| [`set_game_speed`](updates.md#set_game_speed) | Pause, or change the speed, when you ask for it |
| [`save_lessons`](updates.md#save_lessons) | Keep what it learned for later matches |
| [`leave`](updates.md#leave) | Leave the game |
| [`call_tool`](updates.md#call_tool) | Use a tool that an update brought while the client was open |
| **[Reading the game](queries.md)** | |
| [`get_summary`](queries.md#get_summary) | Resources, unit counts and what is idle |
| [`get_guide`](queries.md#get_guide) | How to win, and a short [strategy guide](guide.md) |
| [`get_map`](queries.md#get_map) | Size, wind and metal spots |
| [`get_overview`](queries.md#get_overview) | A small picture of the terrain and the enemy's defences |
| [`get_path`](queries.md#get_path) | Whether and how a unit gets somewhere |
| [`compare_strength`](queries.md#compare_strength) | Whether an attack would succeed |
| [`list_teams`](queries.md#list_teams) | Allies and enemies |
| [`list_units`](queries.md#list_units) | Units by area, kind or name |
| [`list_features`](queries.md#list_features) | Wrecks, rocks and trees |
| [`get_unit`](queries.md#get_unit) | One unit in detail |
| [`get_unit_type`](queries.md#get_unit_type) | What a type of unit costs and can do |
| [`list_build_options`](queries.md#list_build_options) | What a builder or factory can build |
| [`find_build_position`](queries.md#find_build_position) | The nearest legal place for a building |
| **[Giving orders](orders.md)** | |
| [`give_orders`](orders.md#give_orders) | Every command to units |
| [`plan_opening`](orders.md#plan_opening) | Say before the match what to build first |
| **[Groups and standing orders](groups.md)** | |
| [`set_group`](groups.md#set_group) | Name a group and give it rules |
| [`list_groups`](groups.md#list_groups) | How each group is doing |
| **[Scripts](scripts.md)** | |
| [`run_script`](scripts.md#run_script) | Run a Lua script for a group |
| [`stop_script`](scripts.md#stop_script) | Stop it |
| [`list_scripts`](scripts.md#list_scripts) | What runs, and what the library has |

## Common to all

**Places** are `x` and `z` in elmos, the game's unit of length, from the north-west corner of the map. `x` grows to the east and
`z` to the south. A map is often 6,000 to 16,000 elmos wide.

**Units** have an ID while they live, such as `1680`, and a type with an internal name, such as `armflash` for a Blitz. Names
of the Armada begin with `arm`, of the Cortex with `cor`, and of the Legion with `leg`. Zero-K has no factions, and names such as
`factorycloak`.

**Time** is in seconds of the game.

**`player`** comes on top of the parameters below in a client that runs the server with `--chats`: every tool but `join` then
needs the `player` that `join` returned.

**Results** are JSON. What is absent or left out is not known, not there, or at its normal value. When a call fails, the result
is the reason in plain English, for example:

```text
None of these is one of your living units: 999999
```

**What the AI sees** is what its team sees. The engine itself applies this: units out of sight are missing from every result,
and radar contacts have no name. The add-on remembers enemy *buildings* that the team saw, as the game does for a player.
