# Giving orders

One tool gives every command to units, with up to 100 orders in a call.

## `give_orders`

{{ tool give_orders }}

!!! info "The AI gets a shorter result"

    The result above is what the game returns. The server shortens it: `done` counts the orders that went through, `others` lists the
    rest with their position in the call, and `places` has only the buildings that went somewhere else than asked.

??? example "The first orders of a match"

    The commander builds three extractors, four wind turbines and a vehicle plant, one after another. The plant starts on two
    construction vehicles as soon as it is finished. The fourth order names a unit
    that does not exist.

    ```json
    {
      "orders": [
        { "unit_ids": [1680], "command": "build", "name": "armmex", "x": 710, "z": 7109, "count": 3, "radius": 1500 },
        { "unit_ids": [1680], "command": "build", "name": "armwin", "x": 510, "z": 7109, "count": 4, "queue": true },
        { "unit_ids": [1680], "command": "build", "name": "armvp", "x": 1010, "z": 7109, "queue": true, "then_produce": [{ "name": "armcv", "count": 2 }] },
        { "unit_ids": [999999], "command": "stop" }
      ]
    }
    ```

    The result:

    ```json
    {
      "done": 3,
      "places": {
        "1": [[816, 7072], [528, 7168], [800, 7424]],
        "2": [[504, 7112], [552, 7112], [504, 7064], [456, 7112]]
      },
      "others": [
        { "order": 4, "ok": false, "error": "None of these is one of your living units: 999999" }
      ]
    }
    ```

When a building has no place, the error says why, so that the AI need not guess:

    Found no place for armmex within 100 elmos of 2032, 1072: metal spot 2032, 1072: armck 9823 has it queued

??? example "A factory that keeps producing"

    ```json
    {
      "orders": [
        { "unit_ids": [22467], "command": "repeat", "enabled": true },
        { "unit_ids": [22467], "command": "produce", "name": "armflash", "count": 10 }
      ],
      "then_wait": true
    }
    ```

## Units in a fight

An AI needs seconds for each answer, so in BAR the game steers the armed ground units and ships of an AI's team while they carry out a `fight` order:

- They step back from enemies of shorter range, and go on shooting.
- They shoot at the same enemy, as many as it takes to destroy it.
- A badly damaged unit pulls back once, so that the enemies pick another.
- Units that only lose to enemies of longer range, and can't get close to them, fall back to the nearest turret or factory.
  The AI hears of it with a `fell_back` event.

With `commit: true` in the order, units do not fall back, and no standing order but `stay_within` calls them off.

`move` and `attack` do none of this, and neither do scripted groups or your own units. In Zero-K the game's own unit AI does it.

## Arriving together

{{ section modules/mcp_bridge/README.md # Arriving together }}

## Targets out of sight

{{ section modules/mcp_bridge/README.md # Targets out of sight }}

## `plan_opening`

{{ tool plan_opening }}

In the lobby the AI has time to think, so it plans its opening there. The game carries it out in the first moment of the match, on the
places nearest to where the team starts. The plan stays for the next matches of the same chat.

## Commands

{{ table modules/mcp_bridge/README.md # Orders # `command` }}

## Unfinished buildings

{{ section modules/mcp_bridge/README.md # Unfinished buildings }}

## Priorities

{{ section modules/mcp_bridge/README.md # Priorities }}

## Dangers on the way

{{ section modules/mcp_bridge/README.md # Dangers on the way }}

## Builders that flee

{{ section modules/mcp_bridge/README.md # Builders that flee }}

## Units that have run out of orders

{{ section modules/mcp_bridge/README.md # Units without orders }}

## Nukes and other missiles

{{ section modules/mcp_bridge/README.md # Missiles }}
