-- Finds where a building may go: the nearest legal place that no builder of the team has queued a building on.
-- Runs as the team, so it does not avoid what the team cannot see.

local buildSites = require("modules/mcp_bridge/build_sites")
local gameFacts = require("modules/mcp_bridge/game_facts")
local unitKinds = require("modules/mcp_bridge/unit_kinds")

local BUILD_SEARCH_STEP = Game.squareSize * Game.footprintScale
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

---@param queued McpBuildSite[]
---@param unitDefID UnitDefID
---@param x number on the build grid
---@param z number
---@param facing integer
---@return boolean
local function canBuildAt(queued, unitDefID, x, z, facing)
	return Spring.TestBuildOrder(unitDefID, x, Spring.GetGroundHeight(x, z), z, facing) ~= 0
		and not buildSites.FindOverlap(queued, { defID = unitDefID, x = x, z = z, facing = facing })
end

---Whether an extractor is on its way there. A spot has several places that do not overlap, but the first extractor takes it all.
---@param spot McpSpot
---@param isMetal boolean
---@param queued McpBuildSite[]
---@return boolean
local function isClaimed(spot, isMetal, queued)
	for _, site in ipairs(queued) do
		if
			isExtractor(UnitDefs[site.defID], isMetal)
			and math.distance2dSquared(site.x, site.z, spot.x, spot.z) <= Game.extractorRadius ^ 2
		then
			return true
		end
	end
	return false
end

---@param teamID TeamID
---@param unitDefID UnitDefID
---@param spots McpSpot[]
---@param isMetal boolean
---@param queued McpBuildSite[]
---@param area MCPArea
---@param facing integer
---@return { x: number, z: number }?
local function findSpotPosition(teamID, unitDefID, spots, isMetal, queued, area, facing)
	local best, bestDistance = nil, area.radius * area.radius
	for index, spot in ipairs(spots) do
		local distance = math.distance2dSquared(spot.x, spot.z, area.x, area.z)
		if distance <= bestDistance and not isClaimed(spot, isMetal, queued) then
			local positions
			local occupantID = getSpotOccupant(spot, isMetal)
			if not occupantID then
				positions = Script.LuaUI.McpGetSpotPositions(isMetal, index, unitDefID, facing)
			elseif isUpgrade(teamID, occupantID, UnitDefs[unitDefID]) then
				local x, _, z = Spring.GetUnitPosition(occupantID)
				positions = { { x = x, z = z } }
			end
			local legal = {}
			for _, position in ipairs(positions or {}) do
				if canBuildAt(queued, unitDefID, position.x, position.z, facing) then
					legal[#legal + 1] = position
				end
			end
			if legal[1] then
				best, bestDistance = math.getClosestPosition(spot.x, spot.z, legal), distance
			end
		end
	end
	return best
end

---Walks square rings outwards. Spring.ClosestBuildPos would be faster, but it gives away units the team cannot see.
---@param unitDefID UnitDefID
---@param queued McpBuildSite[]
---@param area MCPArea
---@param facing integer
---@return { x: number, z: number }?
local function findOpenPosition(unitDefID, queued, area, facing)
	local best, bestDistance = nil, area.radius * area.radius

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
			and canBuildAt(queued, unitDefID, buildX, buildZ, facing)
		then
			best, bestDistance = { x = buildX, z = buildZ }, distance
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
	return best
end

---@param teamID TeamID
---@param unitDefID UnitDefID
---@param area MCPArea
---@param facing integer
---@param ignored UnitID[]? builders whose queues are about to be replaced
---@return { x: number, z: number }? position
---@return string? err
local function find(teamID, unitDefID, area, facing, ignored)
	local spots = Script.LuaUI.McpGetSpots()
	if not spots then
		return nil, SPOTS_UNKNOWN
	end
	local unitDef = UnitDefs[unitDefID]
	local queued = getTeamBuildSites(teamID, ignored)
	local position
	if isExtractor(unitDef, true) and not spots.isMetalMap then
		position = findSpotPosition(teamID, unitDefID, spots.metal, true, queued, area, facing)
	elseif isExtractor(unitDef, false) then
		position = findSpotPosition(teamID, unitDefID, spots.geo, false, queued, area, facing)
	else
		position = findOpenPosition(unitDefID, queued, area, facing)
	end
	if not position then
		return nil,
			("Found no place for %s within %g elmos of %g, %g. Try a larger radius or another position"):format(
				unitDef.name,
				area.radius,
				area.x,
				area.z
			)
	end
	return position
end

return {
	Find = find,
	GetSpotOccupant = getSpotOccupant,
	SPOTS_UNKNOWN = SPOTS_UNKNOWN,
}
