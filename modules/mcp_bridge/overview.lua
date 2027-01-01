-- A coarse picture of the map and the way across it, small enough for an LLM to read often.
-- Runs like queries.lua, as the team, so it tells only what the team may see.

local Routes = require("modules/mcp_bridge/routes")
local enemyMemory = require("modules/mcp_bridge/enemy_memory")
local unitKinds = require("modules/mcp_bridge/unit_kinds")

local MAX_CELLS = 16 -- along the longer side of the map
local CELL_STEP = 512 -- elmos
local SAMPLES = 4 -- along each side of a cell

-- What the game's tanks can cross.
local MAX_SLOPE = 0.11
local MAX_DEPTH = 20 -- elmos

local OPEN, STEEP, DEEP = ".", "^", "~"
local CLEAR, UNARMED = ".", "b"
local MAX_DIGIT = 9

local WAYPOINT_COUNT = 6
local ARRIVED = 128 -- elmos; a path ends about this near to where it leads, or else stops short of it

local SIGHT_STEP, MAX_SIGHT_SAMPLES = 200, 100 -- elmos, and at most so many along a path

local overview = {}

---@param x number
---@param z number
---@return string
local function getTerrain(x, z)
	if Spring.GetGroundHeight(x, z) < -MAX_DEPTH then
		return DEEP
	end
	local _, _, _, slope = Spring.GetGroundNormal(x, z)
	return slope > MAX_SLOPE and STEEP or OPEN
end

---What most of the cell is, going by a grid of samples.
---@param left number
---@param top number
---@param cell integer
---@return string
local function getMainTerrain(left, top, cell)
	local counts = { [OPEN] = 0, [STEEP] = 0, [DEEP] = 0 }
	for column = 1, SAMPLES do
		for row = 1, SAMPLES do
			local x = math.min(left + (column - 0.5) * cell / SAMPLES, Game.mapSizeX - 1)
			local z = math.min(top + (row - 0.5) * cell / SAMPLES, Game.mapSizeZ - 1)
			local terrain = getTerrain(x, z)
			counts[terrain] = counts[terrain] + 1
		end
	end
	if counts[DEEP] * 2 > SAMPLES * SAMPLES then
		return DEEP
	end
	return counts[STEEP] > counts[OPEN] and STEEP or OPEN
end

---@param memories McpMemory[]
---@param left number
---@param top number
---@param cell integer
---@return string
local function getEnemies(memories, left, top, cell)
	local x, z = left + cell / 2, top + cell / 2
	local guns, isBuiltOn = 0, false
	for _, memory in ipairs(memories) do
		local isInside = memory.x >= left and memory.x < left + cell and memory.z >= top and memory.z < top + cell
		local range = unitKinds.GetSurfaceRange(UnitDefs[memory.defID])
		if range > 0 and (isInside or math.distance2dSquared(x, z, memory.x, memory.z) <= range * range) then
			guns = guns + 1
		end
		isBuiltOn = isBuiltOn or isInside
	end
	if guns > 0 then
		return tostring(math.min(guns, MAX_DIGIT))
	end
	return isBuiltOn and UNARMED or CLEAR
end

---@param cell integer
---@param describe fun(left: number, top: number, cell: integer): string
---@return string[] rows from north to south, with one character for each cell from west to east
local function drawGrid(cell, describe)
	local rows = {}
	for top = 0, Game.mapSizeZ - 1, cell do
		local row = {}
		for left = 0, Game.mapSizeX - 1, cell do
			row[#row + 1] = describe(left, top, cell)
		end
		rows[#rows + 1] = table.concat(row)
	end
	return rows
end

---@param teamID TeamID
---@return table
function overview.GetOverview(teamID)
	local longest = math.max(Game.mapSizeX, Game.mapSizeZ)
	local cell = math.ceil(longest / MAX_CELLS / CELL_STEP) * CELL_STEP
	local memories = enemyMemory.GetAll(teamID)
	return {
		cell = cell,
		terrain = drawGrid(cell, getMainTerrain),
		enemies = memories[1] and drawGrid(cell, function(left, top)
			return getEnemies(memories, left, top, cell)
		end),
	}
end

---@param points number[][]
---@return integer[][] some of the points, evenly spread, the last one included
local function pickWaypoints(points)
	local waypoints = {}
	local count = math.min(WAYPOINT_COUNT, #points - 1)
	for i = 1, count do
		local point = points[1 + math.floor(i * (#points - 1) / count + 0.5)]
		waypoints[i] = { math.floor(point[1] + 0.5), math.floor(point[3] + 0.5) }
	end
	return waypoints
end

---@param points number[][]
---@return number? share of the way that the team does not see now, nil when it sees all
local function getUnseenShare(points)
	local length = Routes.GetLength(points)
	local count = math.max(math.min(math.ceil(length / SIGHT_STEP), MAX_SIGHT_SAMPLES), 1)
	local unseen, walked, taken = 0, 0.0, 0
	for i = 2, #points do
		local from, to = points[i - 1], points[i]
		local leg = math.sqrt(math.distance2dSquared(from[1], from[3], to[1], to[3]))
		while taken < count and (taken + 1) * length / count <= walked + leg + 1 do
			taken = taken + 1
			local share = leg > 0 and math.min((taken * length / count - walked) / leg, 1) or 1
			local x, z = from[1] + (to[1] - from[1]) * share, from[3] + (to[3] - from[3]) * share
			if not Spring.IsPosInLos(x, Spring.GetGroundHeight(x, z), z) then
				unseen = unseen + 1
			end
		end
		walked = walked + leg
	end
	return unseen > 0 and math.ceil(unseen / count * 100) / 100 or nil
end

---@param teamID TeamID
---@param unitID UnitID one of the team's own
---@param x number
---@param z number
---@param enemies McpEnemyGroups?
---@return table? result
---@return string? err
function overview.GetPath(teamID, unitID, x, z, enemies)
	local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
	if unitDef.speed <= 0 then
		return nil, ("Unit %d cannot move"):format(unitID)
	elseif x < 0 or z < 0 or x > Game.mapSizeX or z > Game.mapSizeZ then
		return nil, "`x` and `z` must be on the map"
	elseif not Routes.CanTell(unitDef) then
		return nil, "This game has path finding switched off on this version of the engine. Units still find their way"
	end
	local from = { Spring.GetUnitPosition(unitID) }
	local goal = { x, Spring.GetGroundHeight(x, z), z }
	local points = Routes.Find(unitDef, from, goal)
	if not points then
		return { reachable = false }
	end
	local last = points[#points]
	local found = Routes.GetEnemies(teamID, unitDef.canFly or false, enemies)
	local function describe(way)
		local length = Routes.GetLength(way)
		local threats = Routes.PickThreats(found, way)
		local function count(areBuildings)
			return Routes.CountByName(table.filterArray(threats, function(threat)
				return threat.isBuilding == areBuildings
			end))
		end
		return {
			length = math.floor(length + 0.5),
			seconds = math.floor(length / unitDef.speed + 0.5),
			waypoints = pickWaypoints(way),
			guns = count(true),
			troops = count(false),
			unseen = getUnseenShare(way),
		}
	end
	local path = describe(points)
	path.reachable = math.distance2dSquared(last[1], last[3], x, z) <= ARRIVED * ARRIVED
	if path.guns or path.troops then
		local _, detour = Routes.FindDetour(unitDef, from, goal, points, found)
		path.detour = detour and describe(detour)
	end
	return path
end

return overview
