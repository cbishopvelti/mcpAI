# Joining and updates

A chat takes a team, then acts and waits by turns until the match is over.

```mermaid
sequenceDiagram
    participant You
    participant AI
    participant Game
    You->>AI: Join with the code 4827
    AI->>Game: join
    Game-->>AI: seat: your team and instructions
    AI->>Game: wait_for_update
    Game-->>AI: game_start
    loop until game_over
        AI->>Game: get_…, list_…
        AI->>Game: give_orders with then_wait
        Game-->>AI: results, then the next update
    end
```

## `join`

With `--chats`, as in Claude Desktop:

{{ tool join }}

Without `--chats`, as in Claude Code, where the session has a player from the start:

{{ tool join_with_code }}

??? example "Result, in the lobby"

    ```json
    {
      "player": "Claude",
      "reason": "seat",
      "seat": {
        "tell_user": "Tell the user now, in one sentence, that you are connected in the lobby and will play the AI AIoverMCP(1). ...",
        "status": "The player picked you to play as \"AIoverMCP(1)\", on Team 2. The match has not started.",
        "lobby": {
          "role": "ai",
          "name": "AIoverMCP(1)",
          "team": 2,
          "faction": "Random",
          "map": "Avalanche 3.4",
          "instructions": "You play this AI on your own, and you play to win. ...",
          "players": [
            { "name": "Player", "team": 1, "faction": "Armada", "is_ai": false },
            { "name": "AIoverMCP(1)", "team": 2, "faction": "Random", "is_ai": true }
          ]
        }
      }
    }
    ```

### Seats

A `seat` tells an AI which team it has. It comes with `join`, and later with an update or after the result of any tool, whenever
that changes.

| Field | Meaning |
| --- | --- |
| `team_id`, `team_name`, `map` | The team in the match |
| `role` | `ai` when it plays an AI, `helper` when it helps you |
| `instructions` | How [you want it to behave](../play/instructions.md) |
| `lobby` | The match has not started. This has the place that you gave it, and the others |
| `tell_user` | What it should tell you first, because you cannot see in the chat that it is connected. It asks for a message rather than text between tool calls, which Claude Desktop may hide |
| `loaded` | The match comes from a [saved game](../play/saves.md), and from which second it goes on |
| `problem` | It has no team, and why |

## `wait_for_update`

{{ tool wait_for_update }}

The update with `game_start` comes at once. It has a `tell_user`, so that the chat says when the match has started, which it can only
do if it is waiting at that moment, or waits later. `opening` has what the first orders need: the builders, what they can build, and
the nearest free metal spots. With a [planned opening](orders.md#plan_opening), it also has `planned`: how many of its
orders went through. `next_step` tells the AI to order first and read later. A helper gets neither of the two, because the first
orders are yours to give.

??? example "The first update of a match"

    ```json
    {
      "tell_user": "Tell the user now, in one sentence, that the match has started and that you are playing. ...",
      "next_step": "The match is running, and your builder stands idle until you order something. ...",
      "opening": {
        "builders": [{ "unit_id": 1680, "name": "armcom", "x": 710, "z": 7109, "build_options": ["armsolar", "armwin", "armmex", "armlab", "armvp"] }],
        "metal_spots": [[816, 7072], [528, 7168], [800, 7424]],
        "wind_min": 3, "wind_max": 17
      },
      "reason": "event",
      "summary": {
        "time": 1, "started": true, "over": false, "paused": false, "speed": 1,
        "team_id": 0, "faction": "armada", "wind": 9.42,
        "metal": { "current": 1000, "storage": 1000, "income": 2, "expense": 0, "pull": 0 },
        "energy": { "current": 1000, "storage": 1000, "income": 30, "expense": 0, "pull": 0 },
        "own_units": { "armcom": 1 },
        "under_construction": 0,
        "idle_builders": [1680],
        "idle_factories": [],
        "paused_factories": [],
        "visible_enemies": [],
        "remembered_enemies": []
      },
      "events": [
        { "event": "game_start", "time": 0 },
        { "event": "unit_idle", "time": 0, "x": 710, "z": 7109, "units": { "armcom": [1680] } }
      ]
    }
    ```

??? example "A later one"

    ```json
    {
      "reason": "event",
      "changes": {
        "time": 105,
        "idle_factories": [22467],
        "own_units": { "armvp": 1 },
        "metal": { "current": 729, "storage": 1250, "pull": 31, "income": 8.9 },
        "energy": { "current": 994, "storage": 1102, "pull": 91, "income": 106 }
      },
      "events": [
        { "event": "unit_finished", "time": 104, "x": 1008, "z": 7104, "units": { "armvp": [22467] } },
        { "event": "unit_idle", "time": 105, "x": 1008, "z": 7104, "units": { "armvp": [22467] } }
      ]
    }
    ```

### How long it waits

110 seconds at most, unless the AI gives another time up to 120. With `--chats` it waits 30 seconds until the chat has a team,
and while several chats play. When nothing came, the result is `{"timed_out": true}`.

### After the match

The update with `game_over` has a `next_step`: say how the match went, and go on waiting. So the chat is there when you start
the next match, with the same AI in the lobby. After 15 minutes without one, it asks you to write when you have started a match, and stops.

### `then_wait`

`give_orders`, `set_group` and `run_script` can wait too: with `then_wait: true` they return the next update under `update`. This saves a
step. They return at once when an order failed.

## Events

An update carries all events since the last one. Those of one type within 1000 elmos of each other become one: it has `units`
in place of the single `unit_id` and `name`, and `under_attack` has `hits` in place of `count`.

{{ table modules/mcp_bridge/README.md # Updates, widget to server # `event` }}

`attackers` lists the enemies that did it, as far as the team can tell. `unknown_attacker` tells of others
that are out of sight: `{"NE plasma": 600}` means that plasma shots came from the north-east, from at least 600 elmos away. That is how far the
team sees that way, so it is no more than a player could tell.

By default these send an update at once: `game_start`, `game_over`, `under_attack`, `commander_threatened`, `fell_back`, `heavy_losses`, `outmatched`, `unit_idle`, `army_idle`, `unit_destroyed`,
`factory_blocked`, `metal_piling_up`, `standing_order_ended`, `group_empty`, and all about scripts, missiles and nukes. Unarmed buildings have to
be hit three times. The others wait for the next update. Two updates are at least 20 seconds apart, except for the start of the
match, a new fight, a threatened commander, a new factory with nothing to make, and news of nukes. The hits that follow in the same fight, within 700 elmos, wait for the 20 seconds.

The AI does not have to ask to hear of attacks: the result of any other tool ends with `attacks`, the `under_attack`,
`fight`,
`commander_threatened` and `unit_destroyed` events that it has not read yet.

When a fight decides much, the AI can steer it closely: with `micro_seconds` in [`set_updates`](#set_updates), updates come 1 second after an
event and every 5 seconds without one, until that time is over. The first hits of a new fight still come at once. After them, all of a
fight comes as one `fight` event every 5 seconds: what it cost each side, and who has the advantage now. This costs more tokens, so it is meant for the moments that matter.

??? example "Enemies on their way to the commander"

    ```json
    {
      "event": "commander_threatened", "time": 36,
      "unit_id": 11555, "name": "armcom", "x": 7389, "z": 5325, "health": 1,
      "enemies": { "corthud": 13 }, "enemy_metal": 1820,
      "distance": 934, "enemy_x": 6437, "enemy_z": 5344
    }
    ```

{{ section modules/mcp_bridge/README.md # Commanders under threat }}

??? example "A fight that the AI steers"

    ```json
    {
      "event": "fight", "time": 611, "since": 606, "x": 4120, "z": 2980,
      "metal_lost": 330, "metal_killed": 710,
      "lost": { "armstump": 1, "armpw": 2 }, "killed": { "corraid": 3 },
      "advantage": 1.42, "enemies": { "corraid": 5, "corllt": 1 }
    }
    ```

??? example "An attack on an extractor"

    ```json
    {
      "event": "unit_destroyed", "time": 324, "x": 576, "z": 6224,
      "units": { "armmex": 1 },
      "attackers": [{ "unit_id": 2685, "name": "corgator", "x": 743, "z": 6249 }]
    }
    ```

## `set_updates`

{{ tool set_updates }}

## `set_game_speed`

{{ tool set_game_speed }}

## `save_lessons`

For how you look after them, see [lessons between matches](../play/lessons.md).

{{ tool save_lessons }}

## `leave`

Only with `--chats`. A chat also leaves after 30 minutes without a call, or after 6 hours if it has a code.

{{ tool leave }}

## Channel mode

In Claude Code, the game can wake the AI. The server then pushes updates into the session through a
[channel](https://code.claude.com/docs/en/channels), a research preview of Claude Code, and `wait_for_update` and `then_wait` are left out.

1. Add `--channel` to the end of the command:

    ```sh
    claude mcp add beyond-all-reason -- uv run --directory /path/to/games/mcpAI.sdd/server bar-mcp --channel
    ```

2. Start Claude Code with:

    ```sh
    claude --dangerously-load-development-channels server:beyond-all-reason
    ```

Without that option Claude Code drops the updates and says nothing, and it ignores the option in `-p` mode. The server sends the next
update once Claude has made no call for 5 seconds.

!!! note

    Channel mode is tested against the protocol only, not yet in a full match.

## call_tool

{{ tool call_tool }}
