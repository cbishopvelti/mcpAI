-- The scripts that come with the game. They run in the sandbox, with what the README of this module lists. In one file,
-- so that the lobby can have a copy.

return {
	{
		name = "raid",
		description = "Fast units visit places in turn and destroy unarmed buildings there, such as extractors. They skip a place "
			.. "that a gun covers, and run home from armed units. args: spots [[x, z], ..], home [x, z], rounds (default 1)",
		code = [[
local SIGHT = 600

local function go(place)
  give_orders({ command = "move", x = place[1], z = place[2] })
end

-- Returns an unarmed building near the place, or a reason to leave.
local function look(place)
  local target
  for _, enemy in ipairs(enemies_near(place[1], place[2], SIGHT)) do
    if (enemy.range or 0) > 0 then
      return nil, enemy.name
    elseif enemy.is_building and not target then
      target = enemy
    end
  end
  return target
end

local function is_near(place)
  local units = my_units()
  if not units[1] then
    return true
  end
  local unit = get_unit({ unit_id = units[1] })
  return not unit or math.abs(unit.x - place[1]) + math.abs(unit.z - place[2]) < 200
end

local destroyed, skipped = 0, 0
for _ = 1, args.rounds or 1 do
  for _, spot in ipairs(args.spots) do
    go(spot)
    local deadline = time() + 120
    while #my_units() > 0 and time() < deadline do
      wait(0.5)
      local target, danger = look(spot)
      if danger then
        skipped = skipped + 1
        if args.home then
          go(args.home)
          wait(5)
        end
        break
      elseif target then
        give_orders({ command = "attack", target_id = target.unit_id })
        while #my_units() > 0 and time() < deadline do
          wait(0.5)
          local next_target, next_danger = look(spot)
          if next_danger or not next_target or next_target.unit_id ~= target.unit_id then
            if not next_danger then
              destroyed = destroyed + 1
            end
            break
          end
        end
      elseif is_near(spot) then
        break
      end
    end
  end
end
if args.home then
  go(args.home)
end
tell("raid over: " .. destroyed .. " destroyed, " .. skipped .. " places left because of guns, " .. #my_units() .. " units left")
]],
	},
	{
		name = "escort",
		description = "Units stay with builders or others of yours, and fight what comes near them. "
			.. "args: unit_ids (whom to protect), radius (default 700)",
		code = [[
local radius = args.radius or 700
while #my_units() > 0 do
  local protected, enemy
  for _, id in ipairs(args.unit_ids) do
    local unit = get_unit({ unit_id = id })
    if unit then
      protected = protected or unit
      local near = enemies_near(unit.x, unit.z, radius)[1]
      if near and (not enemy or near.distance < enemy.distance) then
        enemy = near
      end
    end
  end
  if not protected then
    tell("escort over: nobody is left to protect")
    return
  end
  if enemy then
    give_orders({ command = "fight", x = enemy.x, z = enemy.z })
  else
    give_orders({ command = "move", x = protected.x + 80, z = protected.z + 80 })
  end
  wait(1.5)
end
]],
	},
	{
		name = "kite",
		description = "Units with a long range hold a place and step back from armed enemies of shorter range that come close, "
			.. "firing on the way. args: x, z, home [x, z] (which way to step back)",
		code = [[
local STEP = 150
local ranges = {}

local function range_of(name)
  ranges[name] = ranges[name] or get_unit_type({ name = name }).max_range or 0
  return ranges[name]
end

give_orders({ command = "fight", x = args.x, z = args.z })
while #my_units() > 0 do
  wait(0.5)
  local back, forward = {}, {}
  local length = math.sqrt((args.home[1] - args.x) ^ 2 + (args.home[2] - args.z) ^ 2)
  local toward_x, toward_z = (args.home[1] - args.x) / math.max(length, 1), (args.home[2] - args.z) / math.max(length, 1)
  for _, id in ipairs(my_units()) do
    local unit = get_unit({ unit_id = id })
    local mine = range_of(unit.name)
    local enemy
    for _, other in ipairs(enemies_near(unit.x, unit.z, mine)) do
      if (other.range or 0) > 0 and not other.is_building then
        enemy = other
        break
      end
    end
    if enemy and enemy.range < mine and enemy.distance < mine * 0.8 then
      back[#back + 1] = {
        unit_ids = { id },
        command = "move",
        x = math.max(0, unit.x + toward_x * STEP),
        z = math.max(0, unit.z + toward_z * STEP),
      }
    elseif not enemy and math.abs(unit.x - args.x) + math.abs(unit.z - args.z) > 300 then
      forward[#forward + 1] = id
    end
  end
  if back[1] then
    give_orders(back)
  end
  if forward[1] then
    give_orders({ unit_ids = forward, command = "fight", x = args.x, z = args.z })
  end
end
]],
	},
	{
		name = "focus_fire",
		description = "Units hold a place and all shoot at one enemy at a time, the armed one with the least health first. "
			.. "args: x, z, radius (default 800)",
		code = [[
local radius = args.radius or 800
local current
local is_home = false
while #my_units() > 0 do
  local best, least
  for _, enemy in ipairs(enemies_near(args.x, args.z, radius)) do
    if enemy.name then
      local health = (get_unit({ unit_id = enemy.unit_id }) or {}).health or 1
      local score = health * get_unit_type({ name = enemy.name }).health
      if (enemy.range or 0) == 0 then
        score = score + 1e6
      end
      if not least or score < least then
        best, least = enemy, score
      end
    end
  end
  if best then
    is_home = false
    if best.unit_id ~= current then
      current = best.unit_id
      give_orders({ command = "attack", target_id = current })
    end
  elseif not is_home then
    current, is_home = nil, true
    give_orders({ command = "fight", x = args.x, z = args.z })
  end
  wait(0.5)
end
]],
	},
	{
		name = "keep_numbers",
		description = "Factories keep this many of each unit type alive, and make first what is furthest below its number. "
			.. 'args: want {"armck": 4, "armflash": 20}',
		code = [[
while #my_units() > 0 do
  local have = get_summary().own_units
  local planned = {}
  for _, id in ipairs(my_units()) do
    if #(get_unit({ unit_id = id }).orders or {}) == 0 then
      local most, least
      for name, count in pairs(args.want) do
        local share = ((have[name] or 0) + (planned[name] or 0)) / count
        if share < 1 and (not least or share < least) then
          -- each factory makes what it can
          for _, option in ipairs(get_unit({ unit_id = id }).build_options or {}) do
            if option == name then
              most, least = name, share
            end
          end
        end
      end
      if most then
        planned[most] = (planned[most] or 0) + 1
        give_orders({ unit_ids = { id }, command = "produce", name = most })
      end
    end
  end
  wait(3)
end
]],
	},
}
