-- Finds where a building may go: the nearest legal place that no builder of the team has queued a building on.
-- For an extractor, the nearest is the one with the shortest way from the asked place, as its builder walks.
-- Runs as the team, so it does not avoid what the team cannot see.

local buildSites = require("modules/mcp_bridge/build_sites")
local gameFacts = require("modules/mcp_bridge/game_facts")
local reach = require("modules/mcp_bridge/reach")
local unitKinds = require("modules/mcp_bridge/unit_kinds")

local BUILD_SEARCH_STEP = Game.squareSize * Game.footprintScale
local MAX_REASONS = 3 -- spots that an error tells of
local SPOTS_UNKNOWN = "Metal and geothermal spots are not known yet. Try again in a moment"

---@class McpSpot
---@field x number
---@field z number
---@field worth number? metal spots only

---@param unitDef UnitDef
---@param isMetal boolean
---@return boolean
local function isExtractor(unitDef, isMetal)
	if isMetal then
		return gameFacts.IsExtractor(unitDef)
	end
	return gameFacts.IsGeothermal(unitDef)
end

---@param spot McpSpot
---@param isMetal boolean
---@return UnitID? unitID
local function getSpotOccupant(spot, isMetal)
	for _, unitID in ipairs(Spring.GetUnitsInCylinder(spot.x, spot.z, Game.extractorRadius)) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		if unitDefID and isExtractor(UnitDefs[unitDefID], isMetal) then
			return unitID
		end
	end
end

---@param memories McpMemory[] enemy buildings out of sight
---@param spot McpSpot
---@param isMetal boolean
---@return boolean
local function isRemembered(memories, spot, isMetal)
	for _, memory in ipairs(memories) do
		if
			isExtractor(UnitDefs[memory.defID], isMetal)
			and math.distance2dSquared(memory.x, memory.z, spot.x, spot.z) <= Game.extractorRadius ^ 2
		then
			return true
		end
	end
	return false
end

---Whether the new extractor may take over from the one on the spot. The game reclaims the old one.
---@param teamID TeamID
---@param occupantID UnitID
---@param unitDef UnitDef
---@return boolean
local function isUpgrade(teamID, occupantID, unitDef)
	local techLevel = gameFacts.GetTechLevel(unitDef)
	return techLevel ~= nil
		and Spring.AreTeamsAllied(teamID, Spring.GetUnitTeam(occupantID))
		and not Spring.GetUnitIsBeingBuilt(occupantID)
		and techLevel > gameFacts.GetTechLevel(UnitDefs[Spring.GetUnitDefID(occupantID)])
end

---@param teamID TeamID
---@param ignored UnitID[]? builders whose queues are about to be replaced
---@return McpBuildSite[]
local function getTeamBuildSites(teamID, ignored)
	local builders = {}
	for _, unitID in ipairs(Spring.GetTeamUnits(teamID)) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		if
			unitDefID
			and unitKinds.GetKind(unitDefID) == "builder"
			and not (ignored and table.contains(ignored, unitID))
		then
			builders[#builders + 1] = unitID
		end
	end
	return buildSites.GetQueued(builders)
end

---@param unitID UnitID
---@return string
local function nameUnit(unitID)
	local unitDefID = Spring.GetUnitDefID(unitID)
	return ("%s %d"):format(unitDefID and UnitDefs[unitDefID].name or "unit", unitID)
end

---@param unitIDs UnitID[]
---@return string
local function nameUnits(unitIDs)
	return nameUnit(unitIDs[1]) .. (unitIDs[2] and (" and %d more"):format(#unitIDs - 1) or "")
end

---@param unitDefID UnitDefID
---@param x number on the build grid
---@param z number
---@param facing integer
---@return boolean
local function isLegal(unitDefID, x, z, facing)
	return Spring.TestBuildOrder(unitDefID, x, Spring.GetGroundHeight(x, z), z, facing) ~= 0
end

---@param unitDef UnitDef
---@param x number
---@param z number
---@return string? problem
local function getDepthProblem(unitDef, x, z)
	local depth = -Spring.GetGroundHeight(x, z)
	if depth < (unitDef.minWaterDepth or -math.huge) then
		return "it needs deeper water"
	elseif depth > (unitDef.maxWaterDepth or math.huge) then
		return "the water is too deep"
	end
end

---The first extractor on its way there. A spot has several places that do not overlap, but the first extractor takes it all.
---@param spot McpSpot
---@param isMetal boolean
---@param queued McpBuildSite[]
---@return McpBuildSite?
local function findClaim(spot, isMetal, queued)
	for _, site in ipairs(queued) do
		if
			isExtractor(UnitDefs[site.defID], isMetal)
			and math.distance2dSquared(site.x, site.z, spot.x, spot.z) <= Game.extractorRadius ^ 2
		then
			return site
		end
	end
end

---@param teamID TeamID
---@param occupantID UnitID
---@return string
local function describeOccupant(teamID, occupantID)
	local occupantTeamID = Spring.GetUnitTeam(occupantID)
	local owner = occupantTeamID == teamID and "your"
		or Spring.AreTeamsAllied(teamID, occupantTeamID) and "an ally's"
		or "an enemy's"
	local state = Spring.GetUnitIsBeingBuilt(occupantID) and "unfinished " or ""
	return ("%s %s%s stands there"):format(owner, state, nameUnit(occupantID))
end

---@param x number
---@param z number
---@return string? problem
local function describeObstacle(x, z)
	for _, unitID in ipairs(Spring.GetUnitsInCylinder(x, z, Game.extractorRadius)) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		if unitDefID and (UnitDefs[unitDefID].speed or 0) == 0 then
			return nameUnit(unitID) .. " is in the way"
		end
	end
end

---@class McpPlaceSearch
---@field teamID TeamID
---@field unitDefID UnitDefID
---@field area MCPArea
---@field facing integer
---@field queued McpBuildSite[]
---@field builderIDs UnitID[]? who are to build it, and so have to get there

---@param search McpPlaceSearch
---@param spot McpSpot
---@param index integer
---@param isMetal boolean
---@return { x: number, z: number }? position
---@return string? problem
local function findPositionOnSpot(search, spot, index, isMetal)
	local teamID, unitDefID, facing = search.teamID, search.unitDefID, search.facing
	local unitDef = UnitDefs[unitDefID]
	local claim = findClaim(spot, isMetal, search.queued)
	if claim then
		return nil, nameUnit(claim.builderID) .. " has it queued"
	end
	local positions
	local occupantID = getSpotOccupant(spot, isMetal)
	if not occupantID then
		positions = Script.LuaUI.McpGetSpotPositions(isMetal, index, unitDefID, facing)
	elseif isUpgrade(teamID, occupantID, unitDef) then
		local x, _, z = Spring.GetUnitPosition(occupantID)
		positions = { { x = x, z = z } }
	else
		return nil, describeOccupant(teamID, occupantID)
	end
	local legal, overlapped = {}, nil
	for _, position in ipairs(positions or {}) do
		if isLegal(unitDefID, position.x, position.z, facing) then
			local site = { defID = unitDefID, x = position.x, z = position.z, facing = facing }
			local overlap = buildSites.FindOverlap(search.queued, site)
			if overlap then
				overlapped = overlap
			else
				legal[#legal + 1] = position
			end
		end
	end
	if not legal[1] then
		if overlapped then
			return nil,
				("%s has %s queued there"):format(nameUnit(overlapped.builderID), UnitDefs[overlapped.defID].name)
		end
		return nil,
			getDepthProblem(unitDef, spot.x, spot.z)
				or (not occupantID and describeObstacle(spot.x, spot.z))
				or "something is in the way"
	end
	local position = math.getClosestPosition(spot.x, spot.z, legal)
	if search.builderIDs and not reach.Split(search.builderIDs, position.x, position.z)[1] then
		return nil, nameUnits(search.builderIDs) .. " cannot get there"
	end
	return position
end

---@param search McpPlaceSearch
---@param spots McpSpot[]
---@param isMetal boolean
---@return { x: number, z: number }? position
---@return string? problem
local function findSpotPosition(search, spots, isMetal)
	local area = search.area
	local kind = isMetal and "metal spot" or "geothermal vent"
	local near = {}
	local nearest ---@type { spot: McpSpot, index: integer, distance: number }?
	for index, spot in ipairs(spots) do
		local entry =
			{ spot = spot, index = index, distance = math.sqrt(math.distance2dSquared(spot.x, spot.z, area.x, area.z)) }
		if not nearest or entry.distance < nearest.distance then
			nearest = entry
		end
		if entry.distance <= area.radius then
			near[#near + 1] = entry
		end
	end
	if not nearest then
		return nil, ("this map has no %s"):format(kind)
	elseif not near[1] then
		return nil, ("there is no %s that near; the nearest is at %d, %d"):format(kind, nearest.spot.x, nearest.spot.z)
	end
	local problems = {}
	local direct ---@type { x: number, z: number }? the first that builders get to, though not from the asked place
	local shortest = reach.PickShortest(near, function(entry)
		local position, problem = findPositionOnSpot(search, entry.spot, entry.index, isMetal)
		if not position then
			if #problems < MAX_REASONS then
				problems[#problems + 1] = ("%s %d, %d: %s"):format(kind, entry.spot.x, entry.spot.z, problem)
			end
			return nil
		end
		entry.position = position
		direct = direct or position
		if not search.builderIDs then
			return entry.distance
		end
		return reach.GetLengthFrom(search.builderIDs[1], area.x, area.z, entry.spot.x, entry.spot.z)
	end)
	if direct then
		return shortest and shortest.position or direct
	end
	local rest = #near - #problems
	return nil, table.concat(problems, "; ") .. (rest > 0 and ("; and %d more"):format(rest) or "")
end

---Walks square rings outwards. Spring.ClosestBuildPos would be faster, but it gives away units the team cannot see.
---@param search McpPlaceSearch
---@return { x: number, z: number }? position
---@return string? problem
local function findOpenPosition(search)
	local unitDefID, area, facing = search.unitDefID, search.area, search.facing
	local best, bestDistance = nil, area.radius * area.radius
	local overlapped ---@type McpBuildSite?

	local function try(offsetX, offsetZ)
		local x, z = area.x + offsetX, area.z + offsetZ
		if x < 0 or z < 0 or x > Game.mapSizeX or z > Game.mapSizeZ then
			return
		end
		local buildX, _, buildZ = Spring.Pos2BuildPos(unitDefID, x, Spring.GetGroundHeight(x, z), z, facing)
		local distance = math.distance2dSquared(buildX, buildZ, area.x, area.z)
		if
			distance <= bestDistance
			and (not best or distance < bestDistance)
			and isLegal(unitDefID, buildX, buildZ, facing)
		then
			local site = { defID = unitDefID, x = buildX, z = buildZ, facing = facing }
			local overlap = buildSites.FindOverlap(search.queued, site)
			if overlap then
				overlapped = overlapped or overlap
			else
				best, bestDistance = { x = buildX, z = buildZ }, distance
			end
		end
	end

	for ring = 0, math.ceil(area.radius / BUILD_SEARCH_STEP) do
		-- Snapping moves a position by at most one step, so later rings hold nothing nearer.
		local nearest = (ring - 1) * BUILD_SEARCH_STEP
		if best and nearest > 0 and nearest * nearest > bestDistance then
			break
		end
		local edge = ring * BUILD_SEARCH_STEP
		for offset = -edge, edge, BUILD_SEARCH_STEP do
			try(offset, -edge)
			if ring > 0 then
				try(offset, edge)
				if offset > -edge and offset < edge then
					try(-edge, offset)
					try(edge, offset)
				end
			end
		end
	end
	if best then
		if search.builderIDs and not reach.Split(search.builderIDs, best.x, best.z)[1] then
			return nil, ("%s cannot get to %d, %d"):format(nameUnits(search.builderIDs), best.x, best.z)
		end
		return best
	elseif overlapped then
		return nil,
			("the last room is taken by what builders have queued, such as the %s of %s"):format(
				UnitDefs[overlapped.defID].name,
				nameUnit(overlapped.builderID)
			)
	end
	return nil,
		getDepthProblem(UnitDefs[unitDefID], area.x, area.z) or "it is too steep, or units and buildings are in the way"
end

---@param teamID TeamID
---@param unitDefID UnitDefID
---@param area MCPArea
---@param facing integer
---@param ignored UnitID[]? builders whose queues are about to be replaced
---@param builderIDs UnitID[]? who are to build it. Places that none of them gets to are left out
---@return { x: number, z: number }? position
---@return string? err
local function find(teamID, unitDefID, area, facing, ignored, builderIDs)
	local spots = Script.LuaUI.McpGetSpots()
	if not spots then
		return nil, SPOTS_UNKNOWN
	end
	local unitDef = UnitDefs[unitDefID]
	local search = {
		teamID = teamID,
		unitDefID = unitDefID,
		area = area,
		facing = facing,
		queued = getTeamBuildSites(teamID, ignored),
		builderIDs = builderIDs,
	}
	local position, problem
	if isExtractor(unitDef, true) and not spots.isMetalMap then
		position, problem = findSpotPosition(search, spots.metal, true)
	elseif isExtractor(unitDef, false) then
		position, problem = findSpotPosition(search, spots.geo, false)
	else
		position, problem = findOpenPosition(search)
	end
	if not position then
		return nil,
			("Found no place for %s within %g elmos of %g, %g: %s"):format(
				unitDef.name,
				area.radius,
				area.x,
				area.z,
				problem
			)
	end
	return position
end

return {
	Find = find,
	GetSpotOccupant = getSpotOccupant,
	GetTeamBuildSites = getTeamBuildSites,
	FindClaim = findClaim,
	IsRemembered = isRemembered,
	SPOTS_UNKNOWN = SPOTS_UNKNOWN,
}
