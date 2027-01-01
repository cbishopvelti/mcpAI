# Groups and standing orders

An AI takes many seconds for each step. So it names a group of its units and gives the group standing orders, which the game
carries out by itself, about once a second.

A direct order, from the AI or from you, goes before a standing order, except that `withdraw` and `evade` go before one from the AI. When the unit has carried it out, it goes back
to its standing order.

## The standing orders

{{ table modules/mcp_bridge/README.md # Groups and standing orders # Standing order }}

A group has at most one of each kind, and only one of `defend`, `attack_when_gathered` and `scout`. None of these goes with
`stay_within`. Builders look for work in this order: `balance_economy`, `rebuild`, `claim_metal`, `reclaim`.

## `set_group`

{{ tool set_group }}

??? example "An army that a factory feeds"

    New tanks join by themselves, retreat when hurt, go back together from a stronger army and stay out of reach of heavy guns:

    ```json
    {
      "group": "army",
      "join_from": [22467],
      "retreat": { "x": 710, "z": 7109 },
      "withdraw": { "x": 710, "z": 7109 },
      "avoid_guns": {}
    }
    ```

    Later, one wave after another, of at least six:

    ```json
    {
      "group": "army",
      "attack_when_gathered": {
        "count": 6, "x": 1510, "z": 7109, "target_x": 10788, "target_z": 6144, "repeat": true
      }
    }
    ```

    The result of the second:

    ```json
    {
      "group": "army",
      "x": 5226, "z": 8404,
      "units": { "armflash": 10 },
      "orders": { "move": 10 },
      "join_from": [22467], "join_kind": "combat",
      "standing_orders": {
        "retreat": { "x": 710, "z": 7109, "below": 0.3, "until": 0.9, "retreating": [] },
        "withdraw": { "x": 710, "z": 7109, "below": 0.7, "withdrawing": 0 },
        "avoid_guns": { "min_range": 800, "guns": 0, "held": 0 },
        "attack_when_gathered": {
          "count": 6, "x": 1510, "z": 7109, "target_x": 10788, "target_z": 6144, "repeat": true,
          "gathered": 0, "on_the_way": 10
        }
      }
    }
    ```

??? example "A builder that expands and keeps the power up"

    ```json
    {
      "group": "builders",
      "add": [12585],
      "claim_metal": { "name": "armmex", "x": 710, "z": 7109, "radius": 2500, "turret": "armllt" },
      "balance_economy": { "x": 410, "z": 7109, "radius": 800, "power": "armwin" }
    }
    ```

??? example "A commander that stays at home, and runs from strong enemies"

    ```json
    { "group": "boss", "add": [31562], "evade": {}, "stay_within": { "x": 710, "z": 7109, "radius": 1500 } }
    ```

## `list_groups`

{{ tool list_groups }}

Each group has:

{{ table modules/mcp_bridge/README.md # Groups and standing orders # Field }}

## Who goes first

- After a direct order, a unit goes back to its standing order or script, once it has been idle for 5 seconds. After an
  order from you, it waits 30 seconds.
- `patrol` and `guard` never end, so the AI has to add such a unit to the group again.
- To leave a unit where it is, the AI removes it from the group.
- `withdraw` and `evade` go before the AI's direct orders, but not before yours. A unit that evades keeps the order for later.
- An order to a whole `group` leaves out the members that are retreating.
- `commit: true` in an order keeps `withdraw`, `evade`, `retreat` and `avoid_guns` from the units until they have carried it out.
- `avoid_guns` lets a `fight` or `attack` go ahead when it leads to a place within the gun's reach.
- `stay_within` turns a unit back at the edge even when the AI ordered it out, but not when you did.
- Builders stay away from a site while armed enemies reach it.
- A building that you or the AI remove on purpose is not rebuilt.

Groups last until the AI leaves its team, and come back with a [saved game](../play/saves.md).
