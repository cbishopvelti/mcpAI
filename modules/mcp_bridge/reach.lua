-- Whether builders can get to where they are to build. The engine takes an order to an island from a bot too, and the bot
-- then walks to the shore and stays there.

local gameFacts = require("modules/mcp_bridge/game_facts")
local unitBlocking = require("common/unitBlocking")

local MARGIN = 64 -- elmos: a builder reaches a building's edge, and an extractor may stand beside the middle of its spot
local KEEP_FRAMES = 30 * Game.gameSpeed
local MAX_TRIED = 5 -- builders of one type

local Reach = {}

---@param unitDef UnitDef
---@param from number[]
---@param x number
---@param z number
---@return boolean
local function hasPath(unitDef, from, x, z)
	local y = Spring.GetGroundHeight(x, z)
	local path =
		Spring.RequestPath(unitDef.moveDef.name, from[1], from[2], from[3], x, y, z, math.max(unitDef.buildDistance, 1))
	local points = path and path:GetPathWayPoints()
	local last = points and points[#points]
	if not last then
		return false
	end
	-- a path to where the unit cannot go ends as near to it as the unit gets
	local reach = unitDef.buildDistance + MARGIN
	return math.distance2dSquared(last[1], last[3], x, z) <= reach * reach
end

---@param unitDef UnitDef
---@return boolean false for what flies or stands still, and in a game that has path finding switched off
local function needsPath(unitDef)
	return not unitDef.canFly and (unitDef.speed or 0) > 0 and unitDef.moveDef ~= nil and not GG.Disable_RequestPath
end

---@type table<UnitID, { expires: integer, results: table<string, boolean> }>
local known = {}

---Whether the unit can get near enough to build there. When that cannot be told, it can.
---@param unitID UnitID
---@param x number
---@param z number
---@return boolean
function Reach.CanBuildAt(unitID, x, z)
	local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
	if not needsPath(unitDef) then
		return true
	end
	local frame = Spring.GetGameFrame()
	local entry = known[unitID]
	if not entry or frame >= entry.expires then
		entry = { expires = frame + KEEP_FRAMES, results = {} }
		known[unitID] = entry
	end
	local key = x .. ":" .. z
	if entry.results[key] == nil then
		entry.results[key] = hasPath(unitDef, { Spring.GetUnitPosition(unitID) }, x, z)
	end
	return entry.results[key]
end

---@param unitIDs UnitID[]
---@param x number
---@param z number
---@return UnitID[] able
---@return UnitID[] unable
function Reach.Split(unitIDs, x, z)
	local able, unable = {}, {}
	for _, unitID in ipairs(unitIDs) do
		local list = Reach.CanBuildAt(unitID, x, z) and able or unable
		list[#list + 1] = unitID
	end
	return able, unable
end

---@param teamID TeamID
---@param unitDefID UnitDefID
---@param matches fun(unitDef: UnitDef): boolean
---@return UnitDefID[] options that the team may build at present
local function getOptions(teamID, unitDefID, matches)
	local options = UnitDefs[unitDefID].buildOptions or {}
	local blocked = options[1] and unitBlocking.getBlockedUnitDefs(teamID, options) or {}
	local matching = {}
	for _, option in ipairs(options) do
		if not blocked[option] and matches(UnitDefs[option]) then
			matching[#matching + 1] = option
		end
	end
	return matching
end

---@param unitDef UnitDef
---@return boolean
local function isFactory(unitDef)
	return unitDef.isFactory or false
end

---@param unitDef UnitDef
---@return boolean
local function isClaimer(unitDef)
	if (unitDef.speed or 0) <= 0 then
		return false
	end
	for _, option in ipairs(unitDef.buildOptions or {}) do
		if gameFacts.IsExtractor(UnitDefs[option]) then
			return true
		end
	end
	return false
end

---Where builders of each type start from that can build extractors: those that the team has, and those that it can get
---from a factory that it has or can build now.
---@param teamID TeamID
---@return table<UnitDefID, number[][]> positions none for a type whose start cannot be told
---@return table<UnitDefID, boolean> isOwned
local function getClaimers(teamID)
	local positions, isOwned = {}, {}
	local isKnown = {} ---@type table<UnitDefID, true>
	local producible = {} ---@type table<UnitDefID, number[]|false>
	local function addProducts(factoryDefID, position)
		for _, unitDefID in ipairs(getOptions(teamID, factoryDefID, isClaimer)) do
			producible[unitDefID] = producible[unitDefID] or position
		end
	end
	for _, unitID in ipairs(Spring.GetTeamUnits(teamID)) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		local unitDef = UnitDefs[unitDefID]
		local position = { Spring.GetUnitPosition(unitID) }
		if isClaimer(unitDef) then
			isOwned[unitDefID] = true
			positions[unitDefID] = positions[unitDefID] or {}
			table.insert(positions[unitDefID], position)
		end
		if not isKnown[unitDefID] then
			isKnown[unitDefID] = true
			if isFactory(unitDef) then
				addProducts(unitDefID, position)
			elseif (unitDef.speed or 0) > 0 then
				-- the factory would stand near its builder, but a commander in the water would build it elsewhere
				local isOnLand = Spring.GetGroundHeight(position[1], position[3]) >= 0
				for _, factoryDefID in ipairs(getOptions(teamID, unitDefID, isFactory)) do
					addProducts(factoryDefID, isOnLand and position or false)
				end
			end
		end
	end
	for unitDefID, position in pairs(producible) do
		positions[unitDefID] = positions[unitDefID] or { position or nil }
	end
	return positions, isOwned
end

---@param unitDef UnitDef
---@param starts number[][]
---@param spots integer[][]
---@return integer[][] reached
---@return integer[][] missed
local function sortSpots(unitDef, starts, spots)
	local reached, missed = {}, {}
	for _, spot in ipairs(spots) do
		local isReached = false
		for i = 1, math.min(#starts, MAX_TRIED) do
			if hasPath(unitDef, starts[i], spot[1], spot[2]) then
				isReached = true
				break
			end
		end
		local list = isReached and reached or missed
		list[#list + 1] = spot
	end
	return reached, missed
end

---@class McpReach
---@field builders string[]
---@field cannot_reach integer[][]? the spots that they do not get to, or else
---@field reaches_only integer[][]? the others, when those are fewer
---@field unknown true? for types that the team does not have yet, when nobody can tell where they would start

---@param teamID TeamID
---@param spots integer[][] each x and z
---@return McpReach[]? reach nil when every type of builder gets everywhere, as far as the bridge can tell
function Reach.Describe(teamID, spots)
	local positions, isOwned = getClaimers(teamID)
	local unitDefIDs = table.sortedKeys(positions)
	local sorted = {} ---@type table<string, { reached: integer[][], missed: integer[][] }>
	local byMissed = {} ---@type table<string, McpReach>
	local rows = {}
	local unknown = {}
	for _, unitDefID in ipairs(unitDefIDs) do
		local unitDef = UnitDefs[unitDefID]
		if needsPath(unitDef) and spots[1] then
			local result = { reached = {}, missed = spots }
			local starts = positions[unitDefID]
			if starts[1] then
				local key =
					table.concat({ unitDef.moveDef.name, unitDef.buildDistance, starts[1][1], starts[1][3] }, ":")
				if not sorted[key] or #starts > 1 then
					local reached, missed = sortSpots(unitDef, starts, spots)
					sorted[key] = { reached = reached, missed = missed }
				end
				result = sorted[key]
			end
			if not result.reached[1] and not isOwned[unitDefID] then
				unknown[#unknown + 1] = unitDef.name -- such as a ship, which does not start on land
			elseif result.missed[1] then
				local names = {}
				for i, spot in ipairs(result.missed) do
					names[i] = spot[1] .. ":" .. spot[2]
				end
				local missedKey = table.concat(names, " ")
				local row = byMissed[missedKey]
				if not row then
					local isMostly = #result.missed > #result.reached
					row = {
						builders = {},
						cannot_reach = not isMostly and result.missed or nil,
						reaches_only = isMostly and result.reached or nil,
					}
					byMissed[missedKey] = row
					rows[#rows + 1] = row
				end
				row.builders[#row.builders + 1] = unitDef.name
			end
		end
	end
	if unknown[1] then
		rows[#rows + 1] = { builders = unknown, unknown = true }
	end
	return rows[1] and rows or nil
end

return Reach
