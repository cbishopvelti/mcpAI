-- Lets the bridge run in Zero-K. Zero-K has no module loader and none of the shared code of Beyond All Reason, so this
-- gives the bridge's files what they use of it: `require`, the names of commands, and a few helpers.
-- The files that load the bridge there are in LuaRules/Gadgets and LuaUI/Widgets of this repository.

local FOLDER = "modules/mcp_bridge/zero_k/"

-- What Zero-K has another version of, by the name that the bridge asks for.
local STAND_INS = {
	["common/weapons"] = FOLDER .. "weapons.lua",
	["common/unitBlocking"] = FOLDER .. "unit_blocking.lua",
	["common/stateCommandIDs"] = "LuaRules/Configs/state_commands.lua",
	["modules/unit_idle_states"] = FOLDER .. "unit_idle_states.lua",
	["modules/custom_firestate_defs"] = FOLDER .. "fire_states.lua",
	["modules/mcp_bridge/game_facts"] = FOLDER .. "game_facts.lua",
	["modules/mcp_bridge/ui_facts"] = FOLDER .. "ui_facts.lua",
	["modules/mcp_bridge/guide"] = FOLDER .. "guide.lua",
}

---Adds to the library what it lacks, for the bridge alone.
---@param library table
---@param additions table
---@return table
local function extend(library, additions)
	return setmetatable(additions, { __index = library })
end

local tableAdditions = {}

function tableAdditions.sortedKeys(tbl, compare)
	local keys = {}
	for key in pairs(tbl) do
		keys[#keys + 1] = key
	end
	table.sort(keys, compare)
	return keys
end

function tableAdditions.toSet(list)
	local set = {}
	for _, value in ipairs(list) do
		set[value] = true
	end
	return set
end

local mathAdditions = {}

function mathAdditions.clamp(value, low, high)
	return math.max(low, math.min(high, value))
end

function mathAdditions.distance2dSquared(x1, z1, x2, z2)
	local x, z = x1 - x2, z1 - z2
	return x * x + z * z
end

function mathAdditions.getClosestPosition(x, z, positions)
	local closest
	local closestDistance = math.huge
	for _, position in ipairs(x and z and positions or {}) do
		local distance = mathAdditions.distance2dSquared(x, z, position.x, position.z)
		if distance < closestDistance then
			closest, closestDistance = position, distance
		end
	end
	return closest
end

---@return table<string|integer, integer|string> commands IDs by name, and names by ID as in CMD
local function readCommands()
	local commands = {}
	for name, id in pairs(VFS.Include("LuaRules/Configs/customcmds.lua", nil, VFS.ZIP)) do
		commands[name], commands[id] = id, name
	end
	return commands
end

---The parts of the gadget handler that Zero-K lacks.
---@param handler table
local function extendGadgetHandler(handler)
	function handler:RegisterProjectile(weaponDefID)
		Script.SetWatchProjectile(weaponDefID, true)
	end

	-- every gadget hears of all commands there
	function handler:RegisterUnitCommand() end
end

---@param env table the gadget or widget that a file of the bridge becomes
return function(env)
	env.table = extend(table, tableAdditions)
	env.math = extend(math, mathAdditions)
	env.GameCMD = readCommands()
	env.Json = Spring.Utilities.json
	if env.gadgetHandler then
		extendGadgetHandler(env.gadgetHandler)
	end
	env.require = function(name)
		return VFS.Include(STAND_INS[name] or (name .. ".lua"), env, VFS.ZIP)
	end
end
