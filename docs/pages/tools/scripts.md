# Scripts

A script is a Lua program that commands one group at the speed of the game. For how you look after them, see
[the script library](../play/scripts.md).

## `run_script`

{{ tool run_script }}

??? example "Run a script of the library"

    ```json
    {
      "group": "army",
      "name": "raid",
      "args": { "spots": [[6568, 6104], [6464, 4856]], "home": [710, 7109] }
    }
    ```

    ```json
    { "group": "army", "script": "raid", "state": "running" }
    ```

??? example "What mistakes look like"

    A name that does not exist, and a loop without a pause:

    ```text
    script:2: attempt to call global 'enemis_near' (a nil value)
    ```

    ```text
    script:1: worked too long without wait()
    ```

## `stop_script`

{{ tool stop_script }}

## `list_scripts`

{{ tool list_scripts }}

??? example "Result, cut to two scripts"

    ```json
    {
      "may_write": true,
      "running": [{ "group": "army", "script": "raid", "units": 4, "seconds": 0, "slowest_ms": 0 }],
      "library": [
        {
          "name": "raid",
          "description": "Fast units visit places in turn and destroy unarmed buildings there, ...",
          "record": { "matches": 1, "won": 0, "lost": 0, "failed_runs": 0, "metal_destroyed": 0, "metal_lost": 0 }
        },
        { "name": "escort", "description": "Units stay with builders or others of yours, and fight what comes near them. ..." }
      ]
    }
    ```

## Write one

This one has a group patrol a circle, and fall back when it is outnumbered:

```lua
local STEPS = 8
local step = 0

while #my_units() > 0 do
  local enemies = enemies_near(args.x, args.z, args.radius + 500)
  if #enemies > #my_units() * 2 then
    give_orders({ command = "move", x = args.home[1], z = args.home[2] })
    tell("falling back from " .. #enemies .. " enemies")
    wait(30)
  else
    step = step + 1
    local angle = 2 * math.pi * step / STEPS
    give_orders({
      command = "fight",
      x = args.x + args.radius * math.cos(angle),
      z = args.z + args.radius * math.sin(angle),
    })
    wait_for("under_attack", 10)
  end
end
```

Its `args` are `x`, `z`, `radius` and `home`. What to keep in mind:

- **Every loop needs a pause**, `wait` or `wait_for`.
- **Ask for `my_units()` again after each pause.** Units die, and you or the AI may take some away.
- **`get_unit` can return `nil`**, for a unit that is dead or out of sight.
- **An enemy on radar has no `name`, `range` or `is_building`.** Write `(enemy.range or 0) > 0`.
- **Put places and names of units in `args`**, so that the script works on any map.

The [scripts that come with the add-on](../play/scripts.md#the-scripts-that-come-with-it) are good examples.

## Limits

| | Limit |
| --- | --- |
| Length of the code | 16,000 characters |
| Scripts at once | 20 for each AI, one for each group |
| Work between two pauses | 500,000 instructions and 16 MiB of memory, then it stops with an error |
| Time in each frame of the game | 2 ms for all scripts together. A script that takes longer goes on in the next frame |
| Orders | 100 in a second |
| Messages with `tell` | 5 in a minute, of up to 200 characters |

A script has no files, no network, no `require`, `loadstring`, `pcall` or metatables, and no text patterns or `rep`. It commands
only the units of its group.

A group with a script keeps `retreat`, `withdraw`, `evade`, `avoid_guns` and `stay_within`. It can have no other standing order.

A direct order, from the AI or from you, borrows a unit from its script. When the unit is done, it gets the script's last order
again. While all units of the group are away, the script pauses.
