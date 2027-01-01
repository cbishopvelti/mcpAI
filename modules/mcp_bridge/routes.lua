-- The way that units take across the map, and the known enemies that can fire at them on it. Runs in the gadget's unsynced
-- half, as the team, so it tells only what the team may know.

local Detours = require("modules/mcp_bridge/detours")
local EnemyGroups = require("modules/mcp_bridge/enemy_groups")
local EnemyMemory = require("modules/mcp_bridge/enemy_memory")
local Strength = require("modules/mcp_bridge/strength")
local unitKinds = require("modules/mcp_bridge/unit_kinds")

local TROOP_MARGIN = 300 -- elmos beyond the range of an enemy that can move, because it comes nearer
local UNKNOWN_REACH = 800 -- elmos, of a moving dot on radar
local RECENT_FRAMES = 120 * Game.gameSpeed -- in which an army that went out of sight still counts where it was seen

local STOPS_SHORT = 256 -- elmos between the end of a path and where it was to lead
local DETOUR_FACTOR, DETOUR_LENGTH = 2, 1000 -- a way is long from this many times the direct one, and so many elmos more
local SAFE_ADVANTAGE = 1.5 -- from which compare_strength says that units should win
local WORTH_A_WARNING = 100 -- metal; cheaper units are often sent to their death, to scout
local SAME_START = 1000 -- elmos; units of one kind that start this near together share a path
local MAX_STARTS = 3 -- for each order
local MAX_SEARCHES = 20 -- for all orders of one call
local MAX_DETOURS = 5 -- looked for in one call, because each takes some milliseconds

---@class McpRouteThreat an enemy that can fire at a unit on its way
---@field unitID UnitID
---@field defID UnitDefID? nil for a dot on radar
---@field isBuilding boolean
---@field x number where the way comes into its reach
---@field z number
---@field distance number to there, along the way

local Routes = {}

---@param from number[]
---@param to number[]
---@return number
local function getDistance(from, to)
	return math.sqrt(math.distance2dSquared(from[1], from[3], to[1], to[3]))
end

---@param unitDef UnitDef
---@return boolean
function Routes.CanTell(unitDef)
	return (unitDef.speed or 0) > 0 and (unitDef.canFly or not GG.Disable_RequestPath)
end

---@param unitDef UnitDef one for which CanTell is true
---@param from number[]
---@param to number[]
---@return number[][]? points nil when there is no path at all
function Routes.Find(unitDef, from, to)
	if unitDef.canFly then
		return { from, to }
	end
	local path = Spring.RequestPath(unitDef.moveDef.name, from[1], from[2], from[3], to[1], to[2], to[3], 0)
	local points = path and path:GetPathWayPoints()
	if not points or not points[1] then
		return nil
	end
	table.insert(points, 1, from)
	return points
end

---@param points number[][]
---@return number
function Routes.GetLength(points)
	local length = 0.0
	for i = 2, #points do
		length = length + getDistance(points[i - 1], points[i])
	end
	return length
end

---Where the way first comes within the reach of a place.
---@param points number[][]
---@param x number
---@param z number
---@param reach number
---@return number? distance along the way, nil when it stays out of reach
---@return number? enterX
---@return number? enterZ
local function findEntry(points, x, z, reach)
	local walked = 0.0
	for i = 1, #points do
		local from, to = points[i], points[i + 1] or points[i]
		local length = getDistance(from, to)
		local dirX, dirZ = 0, 0
		if length > 0 then
			dirX, dirZ = (to[1] - from[1]) / length, (to[3] - from[3]) / length
		end
		-- where the line of this leg is nearest, and how far before that it crosses the circle
		local middle = (x - from[1]) * dirX + (z - from[3]) * dirZ
		local offsetSquared = math.distance2dSquared(from[1] + dirX * middle, from[3] + dirZ * middle, x, z)
		if offsetSquared <= reach * reach then
			local half = math.sqrt(reach * reach - offsetSquared)
			local entry = math.max(middle - half, 0)
			if entry <= math.min(middle + half, length) then
				return walked + entry, from[1] + dirX * entry, from[3] + dirZ * entry
			end
		end
		walked = walked + length
	end
end

---@class McpRouteEnemy : McpDangerZone
---@field unitID UnitID
---@field defID UnitDefID? nil for a dot on radar
---@field isBuilding boolean

---The known enemies that can fire at a unit, as far as the team can tell: buildings that it sees or remembers, and armed
---units that it sees, has on radar or saw lately.
---@param teamID TeamID
---@param isAircraft boolean whether the unit flies. Then only what is made to hit aircraft counts
---@param enemies McpEnemyGroups? without it, only buildings count
---@return McpRouteEnemy[]
function Routes.GetEnemies(teamID, isAircraft, enemies)
	local found = {} ---@type McpRouteEnemy[]
	local function add(enemy, defID, isBuilding)
		local reach = UNKNOWN_REACH
		if defID then
			local range = unitKinds.GetRangeAgainst(UnitDefs[defID], isAircraft)
			reach = range > 0 and range + (isBuilding and 0 or TROOP_MARGIN) or 0
		end
		if reach > 0 then
			found[#found + 1] = {
				unitID = enemy.unitID,
				defID = defID,
				isBuilding = isBuilding,
				x = enemy.x,
				z = enemy.z,
				reach = reach,
			}
		end
	end
	for _, memory in ipairs(EnemyMemory.GetAll(teamID)) do
		add(memory, memory.defID, true)
	end
	for _, contact in ipairs(enemies and enemies:getVisible() or {}) do
		local isBuilding = contact.defID and (UnitDefs[contact.defID].speed or 0) == 0
		if not isBuilding and (contact.defID or EnemyGroups.IsMoving(contact)) then
			add(contact, contact.defID, false)
		end
	end
	local frame = Spring.GetGameFrame()
	for _, troop in ipairs(enemies and enemies:getRemembered() or {}) do
		local isRecent = frame - troop.frame <= RECENT_FRAMES
		if isRecent and not Spring.IsPosInLos(troop.x, Spring.GetGroundHeight(troop.x, troop.z), troop.z) then
			add(troop, troop.defID, false)
		end
	end
	return found
end

---@param found McpRouteEnemy[] from GetEnemies
---@param points number[][]
---@return McpRouteThreat[] threats those whose reach the way enters, the first on the way first
function Routes.PickThreats(found, points)
	local threats = {} ---@type McpRouteThreat[]
	for _, enemy in ipairs(found) do
		local distance, x, z = findEntry(points, enemy.x, enemy.z, enemy.reach)
		if distance then
			threats[#threats + 1] = {
				unitID = enemy.unitID,
				defID = enemy.defID,
				isBuilding = enemy.isBuilding,
				x = x,
				z = z,
				distance = distance,
			}
		end
	end
	table.sort(threats, function(a, b)
		if a.distance ~= b.distance then
			return a.distance < b.distance
		end
		return a.unitID < b.unitID
	end)
	return threats
end

---@param teamID TeamID
---@param unitDef UnitDef of who goes there
---@param points number[][]
---@param enemies McpEnemyGroups?
---@return McpRouteThreat[] threats the first on the way first
function Routes.FindThreats(teamID, unitDef, points, enemies)
	return Routes.PickThreats(Routes.GetEnemies(teamID, unitDef.canFly or false, enemies), points)
end

---Looks for a way around enemies.
---@param unitDef UnitDef
---@param from number[]
---@param to number[]
---@param points number[][] the shortest way
---@param found McpRouteEnemy[] from GetEnemies
---@return number[][]? waypoints to go to first, in this order; nil when there is no way that is much safer and not much longer
---@return number[][]? points the whole way
function Routes.FindDetour(unitDef, from, to, points, found)
	return Detours.Find(unitDef, from, to, points, found, function(legFrom, legTo)
		return Routes.Find(unitDef, legFrom, legTo)
	end, Routes.GetLength)
end

---@param threats McpRouteThreat[]
---@return table<string, integer>? counts by name, nil when there are none
function Routes.CountByName(threats)
	local counts
	for _, threat in ipairs(threats) do
		local name = threat.defID and UnitDefs[threat.defID].name or "unknown"
		counts = counts or {}
		counts[name] = (counts[name] or 0) + 1
	end
	return counts
end

---@class McpRoutePlan what the orders of one call have in common
---@field enemies McpEnemyGroups
---@field ends table<UnitID, number[]> where the orders given so far lead each unit
---@field paths table<string, number[][]|false>
---@field searches integer
---@field detours table<string, { waypoints: number[][], points: number[][] }|false>
---@field detourSearches integer
---@field found table<boolean, McpRouteEnemy[]> by whether they are a danger to aircraft

---@param enemies McpEnemyGroups
---@return McpRoutePlan
function Routes.NewPlan(enemies)
	return { enemies = enemies, ends = {}, paths = {}, searches = 0, detours = {}, detourSearches = 0, found = {} }
end

---Where the unit is when it begins with the order.
---@param plan McpRoutePlan
---@param unitID UnitID
---@param isQueued boolean
---@return number[]
local function getStart(plan, unitID, isQueued)
	if isQueued then
		if plan.ends[unitID] then
			return plan.ends[unitID]
		end
		local queue = Spring.GetUnitCommands(unitID, -1) or {}
		local params = queue[#queue] and queue[#queue].params or {}
		if params[3] then
			return { params[1], params[2], params[3] }
		end
	end
	return { Spring.GetUnitPosition(unitID) }
end

---To be called for each order that sends units somewhere, because the engine does not know of it yet when the next is read.
---@param plan McpRoutePlan
---@param unitIDs UnitID[]
---@param x number
---@param z number
function Routes.NoteEnd(plan, unitIDs, x, z)
	local place = { x, Spring.GetGroundHeight(x, z), z }
	for _, unitID in ipairs(unitIDs) do
		plan.ends[unitID] = place
	end
end

---@class McpRouteStart
---@field unitDef UnitDef
---@field from number[]
---@field unitIDs UnitID[]
---@field metal number
---@field kind string what moves the same way
---@field key string

---@param plan McpRoutePlan
---@param unitIDs UnitID[]
---@param isQueued boolean
---@return McpRouteStart[] starts those with the most metal first
local function gatherStarts(plan, unitIDs, isQueued)
	local starts = {} ---@type McpRouteStart[]
	for _, unitID in ipairs(unitIDs) do
		local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
		if Routes.CanTell(unitDef) then
			local from = getStart(plan, unitID, isQueued)
			local kind = unitDef.canFly and "air" or unitDef.moveDef.name
			local start = table.filterArray(starts, function(other)
				return other.kind == kind and getDistance(other.from, from) <= SAME_START
			end)[1]
			if not start then
				local key = table.concat({ kind, math.floor(from[1]), math.floor(from[3]) }, ":")
				start = { unitDef = unitDef, from = from, unitIDs = {}, metal = 0, kind = kind, key = key }
				starts[#starts + 1] = start
			end
			start.unitIDs[#start.unitIDs + 1] = unitID
			start.metal = start.metal + (unitDef.metalCost or 0)
		end
	end
	table.sort(starts, function(a, b)
		if a.metal ~= b.metal then
			return a.metal > b.metal
		end
		return a.key < b.key
	end)
	return starts
end

---@param plan McpRoutePlan
---@param start McpRouteStart
---@param to number[]
---@return number[][]? points
local function findOnce(plan, start, to)
	local key = table.concat({ start.key, to[1], to[3] }, ":")
	if plan.paths[key] == nil then
		if plan.searches >= MAX_SEARCHES then
			return nil
		end
		plan.searches = plan.searches + (start.unitDef.canFly and 0 or 1)
		plan.paths[key] = Routes.Find(start.unitDef, start.from, to) or false
	end
	return plan.paths[key] or nil
end

---@param value number
---@return integer
local function round(value)
	return math.floor(value + 0.5)
end

---@param plan McpRoutePlan
---@param start McpRouteStart
---@param to number[]
---@param points number[][]
---@param found McpRouteEnemy[]
---@return { waypoints: number[][], points: number[][] }?
local function findDetourOnce(plan, start, to, points, found)
	local key = table.concat({ start.key, to[1], to[3] }, ":")
	if plan.detours[key] == nil then
		if plan.detourSearches >= MAX_DETOURS then
			return nil
		end
		plan.detourSearches = plan.detourSearches + 1
		local waypoints, whole = Routes.FindDetour(start.unitDef, start.from, to, points, found)
		plan.detours[key] = waypoints and { waypoints = waypoints, points = whole } or false
	end
	return plan.detours[key] or nil
end

---@class McpRouteWish
---@field isQueued boolean
---@field isWork boolean? they have something to do there, and stop where their tools reach it. Then only danger counts
---@field isShortest boolean? they go the shortest way, whatever the danger
---@field mayGo (fun(unitID: UnitID, x: number, z: number): boolean)?

---@param teamID TeamID
---@param plan McpRoutePlan
---@param start McpRouteStart
---@param unitIDs UnitID[] all that the order sends there
---@param to number[]
---@param wish McpRouteWish
---@return table? route nil when there is nothing to tell
---@return number? badness to compare it with others
---@return number[][]? waypoints of a detour
local function describeRoute(teamID, plan, start, unitIDs, to, wish)
	local points = findOnce(plan, start, to)
	if not points then
		return nil
	end
	local isAircraft = start.unitDef.canFly or false
	plan.found[isAircraft] = plan.found[isAircraft] or Routes.GetEnemies(teamID, isAircraft, plan.enemies)
	local found = plan.found[isAircraft]
	local length, direct = Routes.GetLength(points), getDistance(start.from, to)
	local arm = wish.isWork and start.unitDef.buildDistance or 0

	---@param way number[][]
	---@return McpRouteThreat[] threats
	---@return number? advantage nil without danger
	local function weigh(way)
		local wayLength = Routes.GetLength(way)
		-- those that reach the units where they start are no news, and going there may be the way out
		local threats = table.filterArray(Routes.PickThreats(found, way), function(threat)
			return threat.distance > 0 and (arm == 0 or threat.distance < wayLength - arm)
		end)
		local advantage = threats[1] and Strength.Weigh(unitIDs, threats, plan.enemies)
		return threats, advantage and advantage < SAFE_ADVANTAGE and advantage or nil
	end

	local threats, advantage = weigh(points)
	local detour = advantage and not wish.isShortest and findDetourOnce(plan, start, to, points, found)
	local isAllowed = detour
		and not (
			wish.mayGo
			and table.any(start.unitIDs, function(unitID)
				return table.any(detour.waypoints, function(waypoint)
					return not wish.mayGo(unitID, waypoint[1], waypoint[3])
				end)
			end)
		)
	local shortest, avoided
	if detour and isAllowed then
		shortest, avoided = length, {}
		local left, isLeft = nil, {}
		left, advantage = weigh(detour.points)
		for _, threat in ipairs(left) do
			isLeft[threat.unitID] = true
		end
		avoided = table.filterArray(threats, function(threat)
			return not isLeft[threat.unitID]
		end)
		threats, points, length = left, detour.points, Routes.GetLength(detour.points)
	end
	local last = points[#points]
	local stopsShort = not wish.isWork and getDistance(last, to) > STOPS_SHORT
	local isLong = not wish.isWork and length >= direct * DETOUR_FACTOR and length - direct >= DETOUR_LENGTH
	if not advantage and not stopsShort and not isLong and not shortest then
		return nil
	end
	local route = {
		length = round(length),
		direct = round(direct),
		shortest = shortest and round(shortest) or nil,
		avoids = avoided and Routes.CountByName(avoided) or nil,
		stops_at = stopsShort and { round(last[1]), round(last[3]) } or nil,
		enemies = advantage and Routes.CountByName(threats) or nil,
		advantage = advantage,
		danger_at = advantage and { round(threats[1].x), round(threats[1].z) } or nil,
		unit_ids = #start.unitIDs < #unitIDs and start.unitIDs or nil,
	}
	return route, advantage and 2 + #threats or stopsShort and 2 or 1, shortest and detour.waypoints or nil
end

---What the client should know of the way that its units take: that it is long, that enemies cover it, or that it ends
---before it gets there. Finds them a way around these enemies, too.
---@param teamID TeamID
---@param plan McpRoutePlan
---@param unitIDs UnitID[]
---@param x number
---@param z number
---@param wish McpRouteWish
---@return table? route the worst of them, nil when there is nothing to tell
---@return { unitIDs: UnitID[], waypoints: number[][] }[] detours that these units are to take
function Routes.Check(teamID, plan, unitIDs, x, z, wish)
	local to = { x, Spring.GetGroundHeight(x, z), z }
	local worst, worstBadness
	local detours = {}
	for i, start in ipairs(gatherStarts(plan, unitIDs, wish.isQueued)) do
		if i > MAX_STARTS or start.metal < WORTH_A_WARNING then
			break
		end
		local route, badness, waypoints = describeRoute(teamID, plan, start, unitIDs, to, wish)
		if route and (not worst or badness > worstBadness) then
			worst, worstBadness = route, badness
		end
		if waypoints then
			detours[#detours + 1] = { unitIDs = start.unitIDs, waypoints = waypoints }
		end
	end
	return worst, detours
end

return Routes
