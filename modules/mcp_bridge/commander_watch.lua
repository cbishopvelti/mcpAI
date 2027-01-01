-- Notices when enemies come for a commander, before they fire at it. A client takes many seconds for each step, so hearing
-- of the first hit is often too late.

local EnemyGroups = require("modules/mcp_bridge/enemy_groups")
local gameFacts = require("modules/mcp_bridge/game_facts")
local unitKinds = require("modules/mcp_bridge/unit_kinds")

local WARNING_SECONDS = 15 -- that an enemy needs to have the commander in range
local MAX_REACH = 3000 -- elmos
local TRAIL = 500 -- elmos; those this close behind belong to the threat, but do not make it one
local UNKNOWN_REACH, UNKNOWN_METAL = 1000, 100 -- what a moving dot on radar counts as
local GUARD_RADIUS = 800 -- elmos
local LOW_HEALTH = 0.5
local WORSE_FACTOR = 2 -- a threat that has grown this much is news again
local CALM_FRAMES = 15 * Game.gameSpeed -- without a threat, after which the next one is news again

local commanderDefIDs = {} ---@type UnitDefID[]
for unitDefID, unitDef in pairs(UnitDefs) do
	if gameFacts.IsCommander(unitDef) then
		commanderDefIDs[#commanderDefIDs + 1] = unitDefID
	end
end

---@class McpCommanderThreat
---@field near number metal of the enemies that are a threat now
---@field metal number of those that come right behind too, as all the rest here
---@field units table<string, integer>
---@field distance number to the nearest
---@field x number their centre
---@field z number

---@class McpWatchedCommander
---@field health number 0 to 1
---@field toldMetal number? of the threat that the client knows of
---@field isLowTold boolean? whether it knows of the low health
---@field threatFrame integer? when there last was one

---@class McpCommanderWatch
---@field private teamID TeamID
---@field private commanders table<UnitID, McpWatchedCommander>
local CommanderWatch = {
	THREAT_METAL = 400, -- for a commander in full health; a damaged one needs less
}
CommanderWatch.__index = CommanderWatch

---@param teamID TeamID
---@return McpCommanderWatch
function CommanderWatch.new(teamID)
	return setmetatable({ teamID = teamID, commanders = {} }, CommanderWatch)
end

---How near an enemy is a threat, and what it counts for.
---@param contact McpContact
---@return number reach 0 for one that cannot hurt a commander
---@return number range within which it is one even as it moves away
---@return number metal
local function getThreat(contact)
	if not contact.defID then
		return EnemyGroups.IsMoving(contact) and UNKNOWN_REACH or 0, 0, UNKNOWN_METAL
	end
	local unitDef = UnitDefs[contact.defID]
	local range = unitKinds.GetSurfaceRange(unitDef)
	if range <= 0 then
		return 0, 0, 0
	end
	local reach = math.min(range + (unitDef.speed or 0) * WARNING_SECONDS, MAX_REACH)
	return reach, math.min(range, MAX_REACH), unitDef.metalCost or 0
end

---@param contacts McpContact[]
---@param x number
---@param z number
---@return McpCommanderThreat? threat nil without enemies near
local function findThreat(contacts, x, z)
	local threat = { near = 0.0, metal = 0.0, units = {}, distance = math.huge, x = 0.0, z = 0.0 }
	local count, isNear = 0, false
	for _, contact in ipairs(contacts) do
		local reach, range, metal = getThreat(contact)
		local distance = math.sqrt(math.distance2dSquared(contact.x, contact.z, x, z))
		local isLeaving = EnemyGroups.IsMoving(contact)
			and (x - contact.x) * contact.speedX + (z - contact.z) * contact.speedZ < 0
		local limit = isLeaving and range or reach
		if limit > 0 and distance <= limit then
			threat.near, isNear = threat.near + metal, true
		end
		if limit > 0 and distance <= limit + TRAIL then
			local name = contact.defID and UnitDefs[contact.defID].name or "unknown"
			threat.units[name] = (threat.units[name] or 0) + 1
			threat.metal = threat.metal + metal
			threat.distance = math.min(threat.distance, distance)
			threat.x, threat.z = threat.x + contact.x, threat.z + contact.z
			count = count + 1
		end
	end
	if not isNear then
		return nil
	end
	threat.x, threat.z = threat.x / count, threat.z / count
	return threat
end

---@param teamID TeamID
---@param commanderID UnitID
---@param x number
---@param z number
---@return number metal in the team's other armed units near the commander
local function getGuard(teamID, commanderID, x, z)
	local metal = 0.0
	for _, unitID in ipairs(Spring.GetUnitsInCylinder(x, z, GUARD_RADIUS, teamID)) do
		local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
		if
			unitID ~= commanderID
			and unitKinds.GetSurfaceRange(unitDef) > 0
			and not Spring.GetUnitIsBeingBuilt(unitID)
		then
			metal = metal + (unitDef.metalCost or 0)
		end
	end
	return metal
end

---The enemies that are coming for a unit, when they are too strong for it and those who guard it.
---@param teamID TeamID
---@param unitID UnitID
---@param contacts McpContact[]
---@param x number
---@param z number
---@param enough number metal of enemies from which they are a threat
---@return McpCommanderThreat? threat all that are near
---@return boolean isStrong
function CommanderWatch.FindThreat(teamID, unitID, contacts, x, z, enough)
	local threat = findThreat(contacts, x, z)
	local isStrong = threat ~= nil and threat.near >= enough and threat.near >= getGuard(teamID, unitID, x, z) / 2
	return threat, isStrong
end

---@param unitID UnitID
---@return number
local function getHealth(unitID)
	local health, maxHealth = Spring.GetUnitHealth(unitID)
	return health and maxHealth > 0 and math.max(health / maxHealth, 0) or 1
end

---@private
---@param unitID UnitID
---@param contacts McpContact[]
---@param frame integer
---@return table? event
function CommanderWatch:checkOne(unitID, contacts, frame)
	local commander = self.commanders[unitID] or { health = 1 }
	self.commanders[unitID] = commander
	local health = getHealth(unitID)
	local isLosing = health < commander.health and health < LOW_HEALTH
	commander.health = health

	local x, _, z = Spring.GetUnitPosition(unitID)
	local threat, isStrong =
		CommanderWatch.FindThreat(self.teamID, unitID, contacts, x, z, CommanderWatch.THREAT_METAL * health)
	if not isStrong and not isLosing then
		if commander.threatFrame and frame - commander.threatFrame >= CALM_FRAMES then
			commander.toldMetal, commander.isLowTold, commander.threatFrame = nil, nil, nil
		end
		return nil
	end
	commander.threatFrame = frame

	local metal = threat and threat.metal or 0
	local isWorse = isStrong and (not commander.toldMetal or metal >= commander.toldMetal * WORSE_FACTOR)
	if not isWorse and (not isLosing or commander.isLowTold) then
		return nil
	end
	commander.toldMetal = isStrong and math.max(metal, commander.toldMetal or 0) or commander.toldMetal
	commander.isLowTold = commander.isLowTold or isLosing
	local event = {
		event = "commander_threatened",
		unit_id = unitID,
		name = UnitDefs[Spring.GetUnitDefID(unitID)].name,
		x = math.floor(x),
		z = math.floor(z),
		health = math.floor(health * 100 + 0.5) / 100,
	}
	if threat then
		event.enemies = threat.units
		event.enemy_metal = math.floor(metal + 0.5)
		event.distance = math.floor(threat.distance + 0.5)
		event.enemy_x, event.enemy_z = math.floor(threat.x + 0.5), math.floor(threat.z + 0.5)
	end
	return event
end

---To be called as the team, about once a second.
---@param contacts McpContact[] the enemies in sight or on radar
---@param frame integer
---@return table[] events
function CommanderWatch:check(contacts, frame)
	local events, alive = {}, {}
	for _, unitID in ipairs(Spring.GetTeamUnitsByDefs(self.teamID, commanderDefIDs)) do
		if not Spring.GetUnitIsDead(unitID) and not Spring.GetUnitIsBeingBuilt(unitID) then
			events[#events + 1] = self:checkOne(unitID, contacts, frame)
			alive[unitID] = self.commanders[unitID]
		end
	end
	self.commanders = alive
	return events
end

return CommanderWatch
