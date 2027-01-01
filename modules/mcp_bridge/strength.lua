-- Tells whether units of the team would win against the enemies at a place, before they are sent there.
-- A force counts as its health times its damage per second, because both grow with its size: twice as many units take twice
-- as long to die, and do twice the damage in that time (Lanchester's square law).

local EnemyGroups = require("modules/mcp_bridge/enemy_groups")
local EnemyMemory = require("modules/mcp_bridge/enemy_memory")
local unitKinds = require("modules/mcp_bridge/unit_kinds")

local DEFAULT_RADIUS, MAX_RADIUS = 1000, 5000 -- elmos
local MAX_ADVANTAGE = 100
-- The side that reaches further fires first and can keep its distance. The power comes from test fights in the engine:
-- units with half the range lost to a force of half their strength. Turrets gain less, as they can't keep their distance.
local RANGE_POWER, TURRET_RANGE_POWER = 3, 1
local MAX_RANGE_FACTOR = 2
local MIN_DAMAGE = 0.2 -- share of the damage that gets through, however much the other side repairs
local UNKNOWN_UNIT = "unknown"
local RECENT_FRAMES = 120 * Game.gameSpeed -- in which an army that went out of sight still counts where it was seen
local MANY_DOTS = 0.5 -- share of the enemies from which the result is a guess
local TURRET_MARGIN = 200 -- elmos beyond the range of a turret, for a fight that a group is in or about to be in
local FRONT_RADIUS = 1200 -- elmos to an enemy, from which a group is about to fight
local FIGHT_RADIUS = 1500 -- elmos around that place, for enemies and for the group itself
local HELP_RADIUS = 1000 -- elmos, for others on the team's side
local WELL_SCOUTED = 0.9 -- share of the area from which an army there would have been seen
local MODEL_SHARE = 0.25 -- of the metal of an army, that the enemies seen must be worth to stand for the rest of it

---@class McpForce
---@field units table<string, integer>
---@field count integer of the known units
---@field unknown integer dots on radar
---@field standing integer those of them that do not move, so may be buildings
---@field metal number
---@field range number the longest
---@field reach number the sum of each unit's range times its damage
---@field surfaceHealth number
---@field airHealth number
---@field surfaceDamage number per second, against what is not in the air
---@field airDamage number
---@field turretDamage number the part of surfaceDamage that buildings do
---@field turretMetal number the part of metal that is in buildings
---@field mending number sum of the health that one build power would restore to each unit in a second
---@field repairers integer construction turrets
---@field buildPower number of those

---@return McpForce
local function newForce()
	return {
		units = {},
		count = 0,
		unknown = 0,
		standing = 0,
		metal = 0,
		range = 0,
		reach = 0,
		surfaceHealth = 0,
		airHealth = 0,
		surfaceDamage = 0,
		airDamage = 0,
		turretDamage = 0,
		turretMetal = 0,
		mending = 0,
		repairers = 0,
		buildPower = 0,
	}
end

---@param unitDef UnitDef
---@return boolean
local function isArmed(unitDef)
	local surface, air = unitKinds.GetDamageByTarget(unitDef)
	return surface > 0 or air > 0
end

---@param force McpForce
---@param unitDef UnitDef
---@param health number?
local function addUnit(force, unitDef, health)
	local surface, air = unitKinds.GetDamageByTarget(unitDef)
	local key = unitDef.canFly and "airHealth" or "surfaceHealth"
	force[key] = force[key] + (health or unitDef.health)
	force.surfaceDamage, force.airDamage = force.surfaceDamage + surface, force.airDamage + air
	force.units[unitDef.name] = (force.units[unitDef.name] or 0) + 1
	force.count = force.count + 1
	if (unitDef.buildTime or 0) > 0 then
		force.mending = force.mending + unitDef.health / unitDef.buildTime
	end
	if (unitDef.speed or 0) == 0 then
		force.turretDamage = force.turretDamage + surface
		force.turretMetal = force.turretMetal + (unitDef.metalCost or 0)
	end
	force.metal = force.metal + (unitDef.metalCost or 0)
	local range = unitKinds.GetSurfaceRange(unitDef)
	force.range, force.reach = math.max(force.range, range), force.reach + range * surface
end

---All of the team's units that are there to fight and can move.
---@param teamID TeamID
---@return UnitID[]
local function getArmy(teamID)
	return table.filterArray(Spring.GetTeamUnits(teamID), function(unitID)
		local unitDefID = Spring.GetUnitDefID(unitID)
		return unitKinds.GetKind(unitDefID) == "combat" and UnitDefs[unitDefID].speed > 0
	end)
end

---@param teamID TeamID
---@param params table
---@param groups McpGroups
---@return UnitID[]? unitIDs
---@return string? err
local function readOwn(teamID, params, groups)
	if params.group ~= nil and params.unit_ids ~= nil then
		return nil, "Give group or unit_ids, not both"
	elseif params.group ~= nil then
		local unitIDs, err = groups:getOrderable(params.group, true)
		if not unitIDs then
			return nil, err --[[@as string]]
		end
		return unitIDs
	elseif params.unit_ids == nil then
		return getArmy(teamID)
	elseif type(params.unit_ids) ~= "table" then
		return nil, "unit_ids must be a list of unit IDs"
	end
	return table.filterArray(params.unit_ids, function(unitID)
		return type(unitID) == "number" and Spring.GetUnitTeam(unitID) == teamID and not Spring.GetUnitIsDead(unitID)
	end)
end

---@param unitIDs UnitID[]
---@return McpForce
local function gatherOwn(unitIDs)
	local force = newForce()
	for _, unitID in ipairs(unitIDs) do
		local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
		if isArmed(unitDef) and not Spring.GetUnitIsBeingBuilt(unitID) then
			addUnit(force, unitDef, (Spring.GetUnitHealth(unitID)))
		end
	end
	return force
end

---What a dot on radar is, if the team remembers a building at that very place.
---@param teamID TeamID
---@param contact McpContact
---@return UnitDefID?
local function getDefID(teamID, contact)
	if contact.defID then
		return contact.defID
	end
	local memory = EnemyMemory.Get(teamID, contact.unitID)
	return memory and memory.x == contact.x and memory.z == contact.z and memory.defID or nil
end

---The armies that went out of sight so lately that they still count where they were, unless the team sees that they left.
---@param enemies McpEnemyGroups
---@return McpRememberedTroop[]
local function getRecent(enemies)
	local frame = Spring.GetGameFrame()
	return table.filterArray(enemies:getRemembered(), function(troop)
		return frame - troop.frame <= RECENT_FRAMES
			and not Spring.IsPosInLos(troop.x, Spring.GetGroundHeight(troop.x, troop.z), troop.z)
	end)
end

---@param force McpForce
---@return number health per second that its construction turrets restore
local function getRepair(force)
	return force.count > 0 and force.buildPower * force.mending / force.count or 0
end

---Adds the construction turrets that have one of the force in reach.
---@param force McpForce
---@param repairers { unitDef: UnitDef, x: number, z: number }[]
---@param places { x: number, z: number }[] of the force
local function addRepairers(force, repairers, places)
	for _, repairer in ipairs(repairers) do
		local reach = repairer.unitDef.buildDistance or 0
		local isNear = table.any(places, function(place)
			return math.distance2dSquared(place.x, place.z, repairer.x, repairer.z) <= reach * reach
		end)
		if isNear then
			force.repairers = force.repairers + 1
			force.buildPower = force.buildPower + (repairer.unitDef.repairSpeed or repairer.unitDef.buildSpeed or 0)
		end
	end
end

---The known enemies at the place, and the buildings that can fire at it.
---@param teamID TeamID
---@param enemies McpEnemyGroups
---@param x number
---@param z number
---@param radius number
---@param isFight boolean leaves out buildings that do not reach the place, and dots that stand
---@return McpForce
local function gatherEnemies(teamID, enemies, x, z, radius, isFight)
	local force = newForce()
	local repairers, places = {}, {}
	local function isWithin(unitX, unitZ, reach)
		return math.distance2dSquared(unitX, unitZ, x, z) <= reach * reach
	end
	local function add(unitDef, unitX, unitZ, health)
		local reach = radius
		if (unitDef.speed or 0) == 0 then
			local range = unitKinds.GetSurfaceRange(unitDef)
			reach = isFight and range + TURRET_MARGIN or math.max(radius, range)
		end
		if isArmed(unitDef) and isWithin(unitX, unitZ, reach) then
			addUnit(force, unitDef, health)
			places[#places + 1] = { x = unitX, z = unitZ }
		elseif (unitDef.speed or 0) == 0 and unitKinds.GetKind(unitDef.id) == "builder" then
			repairers[#repairers + 1] = { unitDef = unitDef, x = unitX, z = unitZ }
		end
	end
	for _, contact in ipairs(enemies:getVisible()) do
		local defID = getDefID(teamID, contact)
		if defID then
			local health, _, _, _, buildProgress = Spring.GetUnitHealth(contact.unitID)
			if not buildProgress or buildProgress >= 1 then
				add(UnitDefs[defID], contact.x, contact.z, health)
			end
		elseif isWithin(contact.x, contact.z, radius) then
			if EnemyGroups.IsMoving(contact) then
				force.unknown = force.unknown + 1
			elseif not isFight then
				force.unknown, force.standing = force.unknown + 1, force.standing + 1
			end
		end
	end
	for _, memory in ipairs(EnemyMemory.GetUnseen(teamID)) do
		add(UnitDefs[memory.defID], memory.x, memory.z)
	end
	for _, troop in ipairs(getRecent(enemies)) do
		if isWithin(troop.x, troop.z, radius) then
			add(UnitDefs[troop.defID], troop.x, troop.z)
			-- one of the dots there is probably this unit
			force.unknown = math.max(force.unknown - 1, 0)
			force.standing = math.min(force.standing, force.unknown)
		end
	end
	addRepairers(force, repairers, places)
	return force
end

---The armed units of all enemies that the team has seen lately, wherever they are.
---@param enemies McpEnemyGroups
---@return McpForce
local function gatherSeen(enemies)
	local force = newForce()
	for _, list in ipairs({ enemies:getVisible(), enemies:getRemembered() }) do
		for _, enemy in ipairs(list) do
			local unitDef = UnitDefs[enemy.defID]
			if unitDef and (unitDef.speed or 0) > 0 and isArmed(unitDef) then
				addUnit(force, unitDef)
			end
		end
	end
	return force
end

---@param force McpForce
---@param other McpForce
---@return number
local function getPower(force, other)
	local health = force.surfaceHealth + force.airHealth
	local target = other.surfaceHealth + other.airHealth
	if target <= 0 then
		return 0
	end
	local damage = (force.surfaceDamage * other.surfaceHealth + force.airDamage * other.airHealth) / target
	return health * math.max(damage - getRepair(other), damage * MIN_DAMAGE)
end

---@param own McpForce
---@param enemy McpForce
---@return number factor for the advantage; 1 when aircraft decide, which cross any range at once
local function getRangeFactor(own, enemy)
	local isAirborne = own.airHealth > own.surfaceHealth or enemy.airHealth > enemy.surfaceHealth
	if isAirborne or own.reach <= 0 or enemy.reach <= 0 then
		return 1
	end
	local ratio = (own.reach / own.surfaceDamage) / (enemy.reach / enemy.surfaceDamage)
	local further = ratio > 1 and own or enemy
	local power = further.turretDamage > further.surfaceDamage / 2 and TURRET_RANGE_POWER or RANGE_POWER
	return math.max(1 / MAX_RANGE_FACTOR, math.min(ratio, MAX_RANGE_FACTOR)) ^ power
end

---@param own McpForce
---@param enemy McpForce
---@return number? advantage nil when no enemy can hurt the units
local function getAdvantage(own, enemy)
	local ownPower, enemyPower = getPower(own, enemy), getPower(enemy, own)
	if enemyPower <= 0 then
		return nil
	end
	local advantage = math.min(ownPower / enemyPower * getRangeFactor(own, enemy), MAX_ADVANTAGE)
	return math.floor(advantage * 100 + 0.5) / 100
end

---@param force McpForce
---@param model McpForce
---@param share number
local function addShare(force, model, share)
	for _, key in ipairs({ "surfaceHealth", "airHealth", "surfaceDamage", "airDamage", "reach", "metal" }) do
		force[key] = force[key] + model[key] * share
	end
end

---Counts each dot on radar as the average enemy unit seen lately, or as the average of the team's units when there is none.
---@param force McpForce
---@param own McpForce
---@param enemies McpEnemyGroups
---@return boolean isLikeSeen whether it was the former
local function guessUnknown(force, own, enemies)
	local seen = gatherSeen(enemies)
	local model = seen.count > 0 and seen or own
	if force.unknown > 0 and model.count > 0 then
		addShare(force, model, force.unknown / model.count)
		force.units[UNKNOWN_UNIT] = force.unknown
	end
	return seen.count > 0
end

---The army that may stand unseen in a place that is badly scouted. The enemy is taken to have as much as the team, or as
---much as the team saw of it when that is more, wherever the team does not know it to be somewhere else.
---@param teamID TeamID
---@param known McpForce the enemies at the place
---@param enemies McpEnemyGroups
---@param x number
---@param z number
---@param radius number
---@param unseenShare number of the place
---@return McpForce? hidden nil when it is not worth a thought
local function guessHidden(teamID, known, enemies, x, z, radius, unseenShare)
	local army, seen = gatherOwn(getArmy(teamID)), gatherSeen(enemies)
	local elsewhere = 0
	for _, contact in ipairs(enemies:getVisible()) do
		local unitDef = UnitDefs[contact.defID]
		local isOutside = math.distance2dSquared(contact.x, contact.z, x, z) > radius * radius
		if isOutside and unitDef and (unitDef.speed or 0) > 0 and isArmed(unitDef) then
			elsewhere = elsewhere + (unitDef.metalCost or 0)
		end
	end
	local metal = (math.max(army.metal, seen.metal) - elsewhere - (known.metal - known.turretMetal)) * unseenShare
	local model = seen.metal >= army.metal * MODEL_SHARE and seen or army
	if metal <= 0 or model.metal <= 0 then
		return nil
	end
	local hidden = newForce()
	addShare(hidden, model, metal / model.metal)
	return hidden
end

---What makes the result less than it seems.
---@param enemy McpForce
---@param isLikeSeen boolean
---@param scouted number share of the place
---@param hidden McpForce?
---@return string?
local function getWarning(enemy, isLikeSeen, scouted, hidden)
	local total = enemy.count + enemy.unknown
	if hidden then
		return string.format(
			"You have seen %d%% of this place lately. advantage takes an army worth %d metal to stand there unseen, "
				.. "and at_best only what you know of. Scout before you attack",
			math.floor(scouted * 100 + 0.5),
			math.floor(hidden.metal + 0.5)
		)
	elseif total == 0 then
		return scouted < WELL_SCOUTED and "You have not seen all of this place lately. There may be enemies there"
			or nil
	elseif enemy.unknown < total * MANY_DOTS then
		return nil
	end
	local parts = {
		string.format(
			"A guess: %d of %d enemies are only dots on radar, each counted as %s",
			enemy.unknown,
			total,
			isLikeSeen and "the average enemy unit you saw lately"
				or "one of your own units, as you saw no enemy unit lately"
		),
	}
	if enemy.standing > 0 then
		parts[2] = string.format("%d of them stand still, and may be harmless buildings", enemy.standing)
	end
	parts[#parts + 1] = "Scout before you attack"
	return table.concat(parts, ". ")
end

---@param force McpForce
---@return table
local function describe(force)
	return {
		units = force.units,
		metal = math.floor(force.metal + 0.5),
		range = force.range > 0 and math.floor(force.range + 0.5) or nil,
		repair_turrets = force.repairers > 0 and force.repairers or nil,
		repair_per_second = force.repairers > 0 and math.floor(getRepair(force) + 0.5) or nil,
	}
end

local Strength = { GetArmy = getArmy }

---To be called as the team.
---@param teamID TeamID
---@param params table
---@param groups McpGroups
---@param enemies McpEnemyGroups
---@param sightMap McpSightMap
---@return table? result
---@return string? err
function Strength.Compare(teamID, params, groups, enemies, sightMap)
	local x, z, radius = params.x, params.z, params.radius or DEFAULT_RADIUS
	if type(x) ~= "number" or type(z) ~= "number" then
		return nil, "`x` and `z` must be numbers in elmos"
	elseif type(radius) ~= "number" or radius <= 0 or radius > MAX_RADIUS then
		return nil, "`radius` must be a number up to " .. MAX_RADIUS
	end
	local unitIDs, err = readOwn(teamID, params, groups)
	if not unitIDs then
		return nil, err
	end
	local own = gatherOwn(unitIDs)
	if own.count == 0 then
		return nil, "None of these units is armed and yours"
	end
	local enemy = gatherEnemies(teamID, enemies, x, z, radius, false)
	local isLikeSeen = guessUnknown(enemy, own, enemies)
	local yours, theirs, atBest = describe(own), describe(enemy), getAdvantage(own, enemy)
	local scouted = sightMap:getShare(x, z, radius, (Spring.GetGameFrame()))
	local hidden = scouted < WELL_SCOUTED and guessHidden(teamID, enemy, enemies, x, z, radius, 1 - scouted) or nil
	local advantage = atBest
	if hidden then
		addShare(enemy, hidden, 1)
		advantage = getAdvantage(own, enemy)
	end
	return {
		yours = yours,
		enemy = theirs,
		advantage = advantage,
		at_best = hidden and atBest or nil,
		scouted = math.floor(scouted * 100 + 0.5) / 100,
		warning = getWarning(enemy, isLikeSeen, scouted, hidden),
	}
end

---How the units would do against these enemies, if they met them all at once. To be called as the team.
---@param unitIDs UnitID[]
---@param threats McpRouteThreat[]
---@param enemies McpEnemyGroups
---@return number? advantage 0 for unarmed units, nil when none of the enemies can hurt them
function Strength.Weigh(unitIDs, threats, enemies)
	local own, enemy = gatherOwn(unitIDs), newForce()
	if own.count == 0 then
		return 0
	end
	for _, threat in ipairs(threats) do
		if threat.defID then
			addUnit(enemy, UnitDefs[threat.defID])
		else
			enemy.unknown = enemy.unknown + 1
		end
	end
	guessUnknown(enemy, own, enemies)
	return getAdvantage(own, enemy)
end

---@class McpOdds
---@field advantage number? nil when no enemy can hurt the units
---@field enemies table<string, integer>

---How a fight at the place goes on, or would go, for the units that are near it and all on their side who are there.
---To be called as the team.
---@param teamID TeamID
---@param unitIDs UnitID[]
---@param x number
---@param z number
---@param enemies McpEnemyGroups
---@param areAllThere boolean? counts units that are still far off as if they were there
---@return McpOdds
function Strength.Assess(teamID, unitIDs, x, z, enemies, areAllThere)
	local function getDistance(unitID)
		local unitX, _, unitZ = Spring.GetUnitPosition(unitID)
		return math.sqrt(math.distance2dSquared(unitX, unitZ, x, z))
	end
	local isCounted = table.toSet(unitIDs)
	local own = table.filterArray(unitIDs, function(unitID)
		return areAllThere or getDistance(unitID) <= FIGHT_RADIUS
	end)
	for _, unitID in ipairs(Spring.GetUnitsInCylinder(x, z, HELP_RADIUS)) do
		local unitTeamID = Spring.GetUnitTeam(unitID)
		if not isCounted[unitID] and unitTeamID and Spring.AreTeamsAllied(unitTeamID, teamID) then
			local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
			local isTurret = (unitDef.speed or 0) == 0
			if not isTurret or getDistance(unitID) <= unitKinds.GetSurfaceRange(unitDef) + TURRET_MARGIN then
				own[#own + 1] = unitID
			end
		end
	end
	local ownForce, enemy = gatherOwn(own), gatherEnemies(teamID, enemies, x, z, FIGHT_RADIUS, true)
	guessUnknown(enemy, ownForce, enemies)
	return { advantage = getAdvantage(ownForce, enemy), enemies = enemy.units }
end

---Where the units fight, or are about to: the one of them that is nearest to an enemy. To be called as the team.
---@param teamID TeamID
---@param unitIDs UnitID[]
---@param enemies McpEnemyGroups
---@return number? x nil when no enemy is near
---@return number? z
function Strength.FindFront(teamID, unitIDs, enemies)
	local places = {} ---@type { x: number, z: number }[]
	for i, unitID in ipairs(unitIDs) do
		local x, _, z = Spring.GetUnitPosition(unitID)
		places[i] = { x = x, z = z }
	end
	local front
	local nearest = 1 -- distance, as a share of the enemy's reach
	local function look(defID, x, z)
		local reach = FRONT_RADIUS
		local unitDef = UnitDefs[defID]
		if unitDef then
			if not isArmed(unitDef) then
				return
			elseif (unitDef.speed or 0) == 0 then
				reach = unitKinds.GetSurfaceRange(unitDef) + TURRET_MARGIN
			end
		end
		for _, place in ipairs(places) do
			local share = math.distance2dSquared(place.x, place.z, x, z) / (reach * reach)
			if share <= nearest then
				front, nearest = place, share
			end
		end
	end
	for _, contact in ipairs(enemies:getVisible()) do
		local defID = getDefID(teamID, contact)
		if defID or EnemyGroups.IsMoving(contact) then
			look(defID, contact.x, contact.z)
		end
	end
	for _, memory in ipairs(EnemyMemory.GetUnseen(teamID)) do
		look(memory.defID, memory.x, memory.z)
	end
	for _, troop in ipairs(getRecent(enemies)) do
		look(troop.defID, troop.x, troop.z)
	end
	if front then
		return front.x, front.z
	end
end

return Strength
