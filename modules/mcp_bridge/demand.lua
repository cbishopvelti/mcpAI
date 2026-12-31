-- What a team's metal and energy are wanted for. The engine tells only the sums.

local GameFacts = require("modules/mcp_bridge/game_facts")

local MAX_ROWS = 8
local MAX_BUILDERS = 12 -- IDs in one row
local MAX_NAMES = 4 -- in an event
local LEAST = 0.01 -- share of a resource, below which a row is not worth reading

---@class McpDemand
---@field builds string? the type under construction
---@field runs string? the type that uses the resources itself
---@field priority string? nil for normal
---@field metal number per second
---@field energy number
---@field count integer of the units that run, or the sites
---@field builders UnitID[]?

---@param value number
---@return number
local function round(value)
	if value >= 10 then
		return math.floor(value + 0.5)
	end
	return math.floor(value * 10 + 0.5) / 10
end

---@param unitID UnitID
---@return boolean
local function isWaiting(unitID)
	-- only factories have a build queue
	local queue = Spring.GetFactoryCommands(unitID, 1)
	if queue then
		return queue[1] ~= nil and queue[1].id == CMD.WAIT
	end
	return Spring.GetUnitCurrentCommand(unitID) == CMD.WAIT
end

---What the unit would use for its building at full speed, however short the resources are.
---@param unitID UnitID
---@param unitDef UnitDef
---@return UnitID? siteID nil when it builds nothing
---@return number metal per second
---@return number energy
local function getConstruction(unitID, unitDef)
	local siteID = (unitDef.buildSpeed or 0) > 0 and Spring.GetUnitIsBuilding(unitID)
	local siteDef = siteID and Spring.GetUnitIsBeingBuilt(siteID) and UnitDefs[Spring.GetUnitDefID(siteID)]
	if not siteDef or isWaiting(unitID) then
		return nil, 0, 0
	end
	local share = unitDef.buildSpeed / math.max(siteDef.buildTime, 1)
	return siteID, --[[@as UnitID]]
		siteDef.metalCost * share,
		siteDef.energyCost * share
end

---@param teamID TeamID
---@return McpDemand[] rows
---@return { metal: number, energy: number } total
local function collect(teamID)
	local rows, byKey, isCounted = {}, {}, {}
	local total = { metal = 0.0, energy = 0.0 }

	local function add(verb, name, priority, countedID, metal, energy)
		local key = verb .. ":" .. name .. ":" .. (priority or "")
		local row = byKey[key]
		if not row then
			row = { [verb] = name, priority = priority, metal = 0.0, energy = 0.0, count = 0 }
			byKey[key] = row
			rows[#rows + 1] = row
		end
		row.metal, row.energy = row.metal + metal, row.energy + energy
		total.metal, total.energy = total.metal + metal, total.energy + energy
		if not isCounted[key .. countedID] then
			isCounted[key .. countedID] = true
			row.count = row.count + 1
		end
		return row
	end

	for _, unitID in ipairs(Spring.GetTeamUnits(teamID)) do
		if not Spring.GetUnitIsBeingBuilt(unitID) then
			local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
			local siteID, metal, energy = getConstruction(unitID, unitDef)
			if siteID then
				local priority = GameFacts.GetPriority(unitID)
				local name = UnitDefs[Spring.GetUnitDefID(siteID)].name
				local row = add("builds", name, priority ~= "normal" and priority or nil, siteID, metal, energy)
				row.builders = row.builders or {}
				row.builders[#row.builders + 1] = unitID
			else
				local _, metalUse, _, energyUse = Spring.GetUnitResources(unitID)
				metalUse, energyUse = math.max(metalUse or 0, 0), math.max(energyUse or 0, 0)
				if metalUse > 0 or energyUse > 0 then
					add("runs", unitDef.name, nil, unitID, metalUse, energyUse)
				end
			end
		end
	end
	return rows, total
end

---@param amount number
---@param total number
---@return number
local function getShare(amount, total)
	return total > 0 and amount / total or 0
end

local Demand = {}

---@param teamID TeamID
---@return McpDemand[]? rows those that want most first, nil when nothing uses anything
function Demand.Describe(teamID)
	local rows, total = collect(teamID)
	local shares, wanted = {}, {}
	for _, row in ipairs(rows) do
		shares[row] = math.max(getShare(row.metal, total.metal), getShare(row.energy, total.energy))
		if shares[row] >= LEAST then
			wanted[#wanted + 1] = row
		end
	end
	table.sort(wanted, function(a, b)
		if shares[a] ~= shares[b] then
			return shares[a] > shares[b]
		end
		return (a.builds or a.runs) .. (a.priority or "") < (b.builds or b.runs) .. (b.priority or "")
	end)
	local described = {}
	for i = 1, math.min(#wanted, MAX_ROWS) do
		local row = wanted[i]
		local builders = row.builders
		if builders then
			for j = #builders, MAX_BUILDERS + 1, -1 do
				builders[j] = nil
			end
		end
		described[i] = {
			builds = row.builds,
			runs = row.runs,
			count = row.count > 1 and row.count or nil,
			priority = row.priority,
			metal = row.metal > 0 and round(row.metal) or nil,
			energy = row.energy > 0 and round(row.energy) or nil,
			builders = builders,
		}
	end
	return described[1] and described or nil
end

---The most of one resource, for an event that says that it ran out.
---@param teamID TeamID
---@param resource "metal"|"energy"
---@return table<string, number>? amounts per second by what is built or runs
function Demand.GetNames(teamID, resource)
	local rows, total = collect(teamID)
	local amounts, names = {}, {}
	for _, row in ipairs(rows) do
		local name = row.builds or row.runs
		if not amounts[name] then
			amounts[name] = 0.0
			names[#names + 1] = name
		end
		amounts[name] = amounts[name] + row[resource]
	end
	table.sort(names, function(a, b)
		return amounts[a] > amounts[b] or amounts[a] == amounts[b] and a < b
	end)
	local most = {}
	for i = 1, math.min(#names, MAX_NAMES) do
		if getShare(amounts[names[i]], total[resource]) >= LEAST then
			most[names[i]] = round(amounts[names[i]])
		end
	end
	return next(most) and most or nil
end

return Demand
