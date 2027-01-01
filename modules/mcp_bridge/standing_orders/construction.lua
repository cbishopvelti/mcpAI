-- For standing orders that have idle builders put up buildings.

local BuildSites = require("modules/mcp_bridge/build_sites")
local EnemyMemory = require("modules/mcp_bridge/enemy_memory")
local Troops = require("modules/mcp_bridge/standing_orders/troops")

-- An order takes a moment to travel to the simulation and show up in the unit's queue.
local TRAVEL_FRAMES = 3 * Game.gameSpeed
local SITE_RADIUS = 16 -- elmos
local DANGER_RADIUS = 800 -- elmos, around units that may come closer
-- The longest guns reach most of the map, and nobody would build anything.
local MAX_DANGER_RADIUS = 1600

---@class McpConstructionSite
---@field defID UnitDefID
---@field x number
---@field z number
---@field facing integer
---@field unitID UnitID? what stands there, finished or not
---@field builderID UnitID?
---@field orderedFrame integer

local Construction = {}

---@param site McpConstructionSite
---@param unitID UnitID
function Construction.Watch(site, unitID)
	local x, _, z = Spring.GetUnitPosition(unitID)
	site.defID, site.unitID, site.x, site.z = Spring.GetUnitDefID(unitID), unitID, x, z
	site.facing = Spring.GetUnitBuildFacing(unitID) or 0
end

---@param teamID TeamID
---@param site McpConstructionSite
---@param exceptUnitID UnitID?
---@return UnitID? unitID a building of the team that stands on the site
function Construction.FindBuilding(teamID, site, exceptUnitID)
	for _, unitID in ipairs(Spring.GetUnitsInCylinder(site.x, site.z, SITE_RADIUS, teamID)) do
		if unitID ~= exceptUnitID and not Spring.GetUnitIsDead(unitID) and not Troops.GetType(unitID).isMobile then
			return unitID
		end
	end
end

---Whether armed enemies are in sight near there, or defences that the team has seen reach it.
---@param teamID TeamID
---@param x number
---@param z number
---@return boolean
function Construction.IsDangerous(teamID, x, z)
	for _, unitID in ipairs(Troops.GetEnemies(teamID, x, z, MAX_DANGER_RADIUS)) do
		local range = Spring.GetUnitDefID(unitID) and Troops.GetType(unitID).range or 0
		if range > 0 and Troops.GetDistance(unitID, x, z) <= math.max(range, DANGER_RADIUS) then
			return true
		end
	end
	for _, memory in ipairs(EnemyMemory.GetUnseen(teamID)) do
		local reach = math.min(Troops.GetDefType(memory.defID).range, MAX_DANGER_RADIUS)
		if math.distance2dSquared(memory.x, memory.z, x, z) <= reach * reach then
			return true
		end
	end
	return false
end

---@param builderID UnitID
---@param site McpConstructionSite
---@return boolean
local function isBuilding(builderID, site)
	for _, command in ipairs(Spring.GetUnitCommands(builderID, -1) or {}) do
		local params = command.params
		if
			command.id == -site.defID
			and params[3]
			and math.distance2dSquared(params[1], params[3], site.x, site.z) < SITE_RADIUS * SITE_RADIUS
		then
			return true
		end
	end
	return false
end

---Looks after the site's builder, and lets go of one that no longer builds there.
---@param troops McpTroops
---@param site McpConstructionSite
---@return "dead"|"idle"|"busy"|nil lost what became of a builder that was let go
function Construction.CheckBuilder(troops, site)
	local builderID = site.builderID
	if not builderID or troops.frame - site.orderedFrame < TRAVEL_FRAMES then
		return nil
	end
	local isAlive = Spring.GetUnitTeam(builderID) == troops.teamID and not Spring.GetUnitIsDead(builderID)
	if isAlive and isBuilding(builderID, site) then
		return nil
	end
	site.builderID = nil
	return not isAlive and "dead" or troops.isIdle(builderID) and "idle" or "busy"
end

---@param troops McpTroops
---@param canDo fun(unitType: McpUnitType): boolean
---@return UnitID[] builderIDs those that can do it and have nothing to do
function Construction.GetFree(troops, canDo)
	local builderIDs = {}
	for _, member in ipairs(troops.members) do
		local unitID = member.unitID
		local unitType = Troops.GetType(unitID)
		if
			canDo(unitType)
			and not unitType.isFactory
			and not member.retreat
			and not member.withdraw
			and not member.evade
			and not troops.isTaken[unitID]
			and troops.isIdle(unitID)
		then
			builderIDs[#builderIDs + 1] = unitID
		end
	end
	return builderIDs
end

---@param troops McpTroops
---@param unitDefID UnitDefID
---@return UnitID[] builderIDs those that can build it and have nothing to do
function Construction.GetFreeBuilders(troops, unitDefID)
	return Construction.GetFree(troops, function(unitType)
		return unitType.buildable[unitDefID] == true
	end)
end

---Gives the order alone, without looking after it.
---@param troops McpTroops
---@param site McpConstructionSite
---@param builderID UnitID
---@param isQueued boolean?
local function send(troops, site, builderID, isQueued)
	local x, y, z = Spring.Pos2BuildPos(site.defID, site.x, Spring.GetGroundHeight(site.x, site.z), site.z, site.facing)
	BuildSites.Remember({ builderID }, { defID = site.defID, x = x, z = z, facing = site.facing })
	troops.command({ builderID }, -site.defID, { x, y, z, site.facing }, isQueued and { "shift" } or nil)
end

---@param troops McpTroops
---@param site McpConstructionSite
---@param builderID UnitID
function Construction.Order(troops, site, builderID)
	site.builderID, site.orderedFrame = builderID, troops.frame
	troops.isTaken[builderID] = true
	send(troops, site, builderID)
end

---Puts another building behind what the builder has been ordered to build. Nobody looks after it.
---@param troops McpTroops
---@param site McpConstructionSite
---@param builderID UnitID
function Construction.Queue(troops, site, builderID)
	send(troops, site, builderID, true)
end

return Construction
