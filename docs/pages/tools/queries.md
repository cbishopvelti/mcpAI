# Reading the game

None of these tools changes anything in the match.

## `get_summary`

{{ tool get_summary }}

??? example "Result"

    ```json
    {
      "time": 624.17, "started": true, "over": false, "paused": false, "speed": 12,
      "team_id": 0, "faction": "armada", "wind": 1,
      "metal": { "current": 1599.18, "storage": 1600, "income": 25, "expense": 8.25, "pull": 8.25 },
      "energy": { "current": 1043.94, "storage": 1207, "income": 64, "expense": 97.5, "pull": 97.5 },
      "own_units": { "armcom": 1, "armcv": 2, "armvp": 1, "armmex": 10, "armwin": 14, "armllt": 1, "armflash": 11 },
      "under_construction": 1,
      "idle_builders": [1680, 13475],
      "idle_factories": [],
      "paused_factories": [],
      "visible_enemies": { "corgator": 1 },
      "remembered_enemies": { "corhllt": 1, "corwin": 5 },
      "enemy_groups": [
        { "x": 6950, "z": 5300, "units": { "corthud": 13 }, "metal": 1820, "heading": "E", "speed": 45 }
      ],
      "remembered_armies": [
        { "x": 8200, "z": 4100, "units": { "corraid": 7 }, "metal": 1540, "heading": "W", "speed": 50, "last_seen": 512 }
      ]
    }
    ```

### What uses metal and energy

{{ section modules/mcp_bridge/README.md # What uses metal and energy }}

### Enemy groups

{{ section modules/mcp_bridge/README.md # Enemy groups }}

## `get_guide`

{{ tool get_guide }}

The [guide](guide.md) has a page of its own.

## `get_map`

{{ tool get_map }}

??? example "Result"

    ```json
    {
      "name": "Supreme Isthmus v2.1",
      "width": 12288, "height": 12288,
      "min_ground": -109.49, "max_ground": 638.67, "water": true,
      "wind_min": 1, "wind_max": 19, "tidal": 21,
      "start_position": { "x": 710, "z": 7109 },
      "metal_spots": { "free": [[6456, 312], [10008, 328], [10392, 592]] },
      "geo_spots": { "free": [[4464, 9600], [1872, 5488], [7824, 2688], [10416, 6800]] },
      "reach": [{ "builders": ["armck", "armcv"], "cannot_reach": [[10008, 328]] }]
    }
    ```

{{ section modules/mcp_bridge/README.md # Reach }}

## `get_overview`

{{ tool get_overview }}

??? example "Result"

    ```json
    {
      "cell": 1024,
      "terrain": [
        "~~~~~.......",
        ".~~~~~......",
        ".~~~~~......",
        "~~~~~~......",
        "..~~~.......",
        "...~~..~~...",
        "...~...~~...",
        ".......~~~~.",
        "......~~~~~~",
        "......~~~~~.",
        "......~~~~~.",
        ".......~~~~~"
      ],
      "enemies": [
        "............",
        "............",
        "............",
        "............",
        "............",
        "...........1",
        "............",
        "............",
        "............",
        "............",
        "............",
        "............"
      ]
    }
    ```

The characters:

{{ table modules/mcp_bridge/README.md # The overview # Grid }}

## `get_path`

{{ tool get_path }}

??? example "Result"

    ```json
    {
      "reachable": true,
      "length": 10867,
      "seconds": 290,
      "waypoints": [[2432, 7232], [4224, 7232], [6400, 6336], [8192, 5146], [9216, 5120], [10788, 6144]],
      "guns": { "corllt": 2 },
      "troops": { "corak": 6 },
      "unseen": 0.74,
      "detour": {
        "length": 12310, "seconds": 328, "unseen": 0.78,
        "waypoints": [[3168, 8160], [5472, 8928], [7200, 7968], [8928, 6816], [9888, 6432], [10788, 6144]]
      }
    }
    ```

## `compare_strength`

{{ tool compare_strength }}

??? example "Result"

    ```json
    {
      "yours": { "units": { "armham": 12 }, "metal": 1560, "range": 380 },
      "enemy": { "units": { "corak": 20 }, "metal": 860, "range": 215 },
      "advantage": 5.76,
      "scouted": 1
    }
    ```

??? example "Result for a base that was hardly scouted"

    ```json
    {
      "yours": { "units": { "armstump": 10 }, "metal": 2250, "range": 350 },
      "enemy": { "units": { "corllt": 2 }, "metal": 180, "range": 435 },
      "advantage": 1.15,
      "at_best": 28.02,
      "scouted": 0.41,
      "warning": "You have seen 41% of this place lately. advantage takes an army worth 1330 metal to stand there unseen, and at_best only what you know of. Scout before you attack"
    }
    ```

{{ section modules/mcp_bridge/README.md # Comparing strength }}

### Armies that lose

{{ section modules/mcp_bridge/README.md # Armies that lose }}

## `list_teams`

{{ tool list_teams }}

??? example "Result"

    ```json
    {
      "teams": [
        { "team_id": 0, "ally_team_id": 0, "name": "AI over MCP", "faction": "armada", "relation": "self", "is_ai": true, "dead": false },
        { "team_id": 1, "ally_team_id": 1, "name": "kalter", "faction": "cortex", "relation": "enemy", "is_ai": true, "dead": false }
      ]
    }
    ```

## `list_units`

{{ tool list_units }}

The kinds:

| `kind` | Units |
| --- | --- |
| `builder` | Construction units, commanders and construction turrets |
| `factory` | Factories |
| `economy` | Buildings that make energy or metal, or store them |
| `combat` | All else that is armed or moves |
| `building` | The rest |

??? example "Own units"

    ```json
    {
      "total": 29,
      "areas": [
        {
          "x": 649, "z": 7176,
          "units": {
            "armwin": 14, "armmex": 3, "armllt": 1,
            "armcom": [1680], "armcv": [13475], "armvp": [22467],
            "armflash": [4246, 4735, 5286, 23318, 29089]
          },
          "orders": { "produce": 1, "none": 6 },
          "unfinished": { "armflash": 1 }
        },
        {
          "x": 755, "z": 5626,
          "units": { "armmex": 2, "armcv": [12585] },
          "orders": { "build": 1 },
          "unfinished": { "armmex": 1 }
        }
      ]
    }
    ```

??? example "Enemies, one of them out of sight"

    ```json
    {
      "total": 7,
      "areas": [
        { "x": 11383, "z": 5617, "remembered": { "corhllt": 1, "corwin": 5 } },
        { "x": 8350, "z": 4893, "health": 0.84, "units": { "corgator": 1 } }
      ],
      "remembered_armed": { "corhllt": { "max_range": 490, "places": [[11264, 5552, 616]] } }
    }
    ```

The fields of an area:

{{ table modules/mcp_bridge/README.md # Lists of units # Field of an area }}

## `list_features`

{{ tool list_features }}

??? example "Result"

    ```json
    {
      "total": 124,
      "areas": [
        { "x": 1800, "z": 8480, "radius": 463, "count": 30, "metal": 75, "energy": 4500 },
        { "x": 2376, "z": 8489, "radius": 193, "count": 4, "metal": 100, "energy": 400 }
      ]
    }
    ```

## `get_unit`

{{ tool get_unit }}

??? example "Result"

    ```json
    {
      "unit_id": 1680, "name": "armcom", "title": "Armada Commander",
      "x": 710, "z": 7109, "max_health": 3700,
      "orders": [],
      "fire_state": "fire_at_will", "move_state": "hold_position", "repeat": false,
      "build_options": ["armsolar", "armwin", "armmstor", "armestor", "armmex"]
    }
    ```

## `get_unit_type`

{{ tool get_unit_type }}

??? example "Result"

    ```json
    {
      "name": "armflash", "title": "Blitz", "description": "Fast Assault Tank",
      "kind": "combat", "tech_level": 1,
      "metal_cost": 110, "energy_cost": 900, "build_time": 2000,
      "health": 730, "speed": 101, "sight": 350, "radar": 0,
      "dps": 90, "max_range": 180, "targets_air": true,
      "metal_make": 0, "energy_make": 0,
      "build_power": 0, "build_range": 128, "build_options": [],
      "footprint": { "x": 32, "z": 32 }
    }
    ```

## `list_build_options`

{{ tool list_build_options }}

??? example "Result"

    ```json
    {
      "options": [
        { "name": "armwin", "title": "Wind Turbine", "kind": "economy", "tech_level": 1, "metal_cost": 40, "energy_cost": 175 },
        { "name": "armmex", "title": "Metal Extractor", "kind": "economy", "tech_level": 1, "metal_cost": 50, "energy_cost": 500 },
        { "name": "armvp", "title": "Vehicle Plant", "kind": "factory", "tech_level": 1, "metal_cost": 590, "energy_cost": 1550 }
      ]
    }
    ```

## `find_build_position`

{{ tool find_build_position }}

??? example "Result"

    ```json
    { "x": 1008, "z": 7104, "facing": 0 }
    ```
