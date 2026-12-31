-- The opening that a client plans before the match, when it knows neither its start place nor, mostly, its faction. The game
-- gives the orders in the first moment of the match, so that the commander does not wait for the client to think.

local GameFacts = require("modules/mcp_bridge/game_facts")

local EXTRACTOR_RADIUS = 2000 -- elmos from the builder

local PREFIXES = { armada = "arm", cortex = "cor", legion = "leg" }

-- What the factions have in common mostly differs only in the prefix of its name. These early ones differ in more.
local COUNTERPARTS = {
	{ arm = "armpw", cor = "corak", leg = "leggob" },
	{ arm = "armflash", cor = "corgator", leg = "leghades" },
	{ arm = "armfav", cor = "corfav", leg = "legscout" },
	{ arm = "armllt", cor = "corllt", leg = "leglht" },
	{ arm = "armmakr", cor = "cormakr", leg = "legeconv" },
}

local PlannedOpening = {}

---@param name string of any faction
---@param faction string?
---@return string name what the faction has in its place, or the same name when it has nothing like it
function PlannedOpening.Translate(name, faction)
	local prefix = PREFIXES[faction]
	local own = prefix and name:match("^%a%a%a")
	if not own or own == prefix or not table.contains({ "arm", "cor", "leg" }, own) then
		return name
	end
	for _, counterparts in ipairs(COUNTERPARTS) do
		if counterparts[own] == name then
			return counterparts[prefix]
		end
	end
	local translated = prefix .. name:sub(4)
	return UnitDefNames[translated] and translated or name
end

---@class McpPlannedStep
---@field name string
---@field count integer?
---@field dx number? elmos east of the builder
---@field dz number? elmos south of it
---@field then_produce McpProduction[]?

---@param steps any
---@return string? err
function PlannedOpening.Check(steps)
	if type(steps) ~= "table" or #steps == 0 or #steps > 20 then
		return "steps must be a list of 1 to 20 buildings"
	end
	for _, step in ipairs(steps) do
		if type(step) ~= "table" or type(step.name) ~= "string" then
			return "Each step needs the name of a building"
		end
		for _, item in ipairs(type(step.then_produce) == "table" and step.then_produce or {}) do
			if type(item) ~= "table" or type(item.name) ~= "string" then
				return "Each unit in then_produce needs a name"
			end
		end
	end
end

---@param steps McpPlannedStep[]
---@param unitID UnitID the builder
---@param faction string?
---@return table[] orders for give_orders
function PlannedOpening.MakeOrders(steps, unitID, faction)
	local x, _, z = Spring.GetUnitPosition(unitID)
	local orders = {}
	for i, step in ipairs(steps) do
		local name = PlannedOpening.Translate(step.name, faction)
		local unitDef = UnitDefNames[name]
		local produce
		if type(step.then_produce) == "table" then
			produce = {}
			for j, item in ipairs(step.then_produce) do
				produce[j] = { name = PlannedOpening.Translate(item.name, faction), count = item.count }
			end
		end
		orders[i] = {
			unit_ids = { unitID },
			command = "build",
			name = name,
			count = step.count,
			x = math.max(0, math.min(Game.mapSizeX, x + (tonumber(step.dx) or 0))),
			z = math.max(0, math.min(Game.mapSizeZ, z + (tonumber(step.dz) or 0))),
			radius = unitDef and GameFacts.IsExtractor(unitDef) and EXTRACTOR_RADIUS or nil,
			then_produce = produce,
			queue = i > 1,
		}
	end
	return orders
end

return PlannedOpening
