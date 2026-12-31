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
local UNKNOWN_UNIT = "unknown"

---@class McpForce
---@field units table<string, integer>
---@field count integer of the known units
---@field unknown integer dots on radar
---@field metal number
---@field range number the longest
---@field reach number the sum of each unit's range times its damage
---@field surfaceHealth number
---@field airHealth number
---@field surfaceDamage number per second, against what is not in the air
---@field airDamage number
---@field turretDamage number the part of surfaceDamage that buildings do

---@return McpForce
local function newForce()
	return {
		units = {},
		count = 0,
		unknown = 0,
		metal = 0,
		range = 0,
		reach = 0,
		surfaceHealth = 0,
		airHealth = 0,
		surfaceDamage = 0,
		airDamage = 0,
		turretDamage = 0,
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
	if (unitDef.speed or 0) == 0 then
		force.turretDamage = force.turretDamage + surface
	end
	force.metal = force.metal + (unitDef.metalCost or 0)
	local range = unitKinds.GetSurfaceRange(unitDef)
	force.range, force.reach = math.max(force.range, range), force.reach + range * surface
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
		local unitIDs, err = groups:getOrderable(params.group)
		if not unitIDs then
			return nil, err --[[@as string]]
		end
		return unitIDs
	elseif params.unit_ids == nil then
		return table.filterArray(Spring.GetTeamUnits(teamID), function(unitID)
			local unitDefID = Spring.GetUnitDefID(unitID)
			return unitKinds.GetKind(unitDefID) == "combat" and UnitDefs[unitDefID].speed > 0
		end)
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

---The known enemies at the place, and the buildings that can fire at it.
---@param teamID TeamID
---@param contacts McpContact[]
---@param x number
---@param z number
---@param radius number
---@return McpForce
local function gatherEnemies(teamID, contacts, x, z, radius)
	local force = newForce()
	local function add(unitDef, unitX, unitZ, health)
		local isBuilding = (unitDef.speed or 0) == 0
		local reach = isBuilding and math.max(radius, unitKinds.GetSurfaceRange(unitDef)) or radius
		if isArmed(unitDef) and math.distance2dSquared(unitX, unitZ, x, z) <= reach * reach then
			addUnit(force, unitDef, health)
		end
	end
	for _, contact in ipairs(contacts) do
		if contact.defID then
			local health, _, _, _, buildProgress = Spring.GetUnitHealth(contact.unitID)
			if not buildProgress or buildProgress >= 1 then
				add(UnitDefs[contact.defID], contact.x, contact.z, health)
			end
		elseif
			EnemyGroups.IsMoving(contact) and math.distance2dSquared(contact.x, contact.z, x, z) <= radius * radius
		then
			force.unknown = force.unknown + 1
		end
	end
	for _, memory in ipairs(EnemyMemory.GetUnseen(teamID)) do
		add(UnitDefs[memory.defID], memory.x, memory.z)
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
	return health * damage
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

---Counts each dot on radar as the average of the known units, or of the other side when none is known.
---@param force McpForce
---@param other McpForce
local function guessUnknown(force, other)
	local model = force.count > 0 and force or other
	if force.unknown == 0 or model.count == 0 then
		return
	end
	local share = force.unknown / model.count
	for _, key in ipairs({ "surfaceHealth", "airHealth", "surfaceDamage", "airDamage", "reach" }) do
		force[key] = force[key] + model[key] * share
	end
	force.units[UNKNOWN_UNIT] = force.unknown
end

---@param force McpForce
---@return table
local function describe(force)
	return {
		units = force.units,
		metal = math.floor(force.metal + 0.5),
		range = force.range > 0 and math.floor(force.range + 0.5) or nil,
	}
end

local Strength = {}

---To be called as the team.
---@param teamID TeamID
---@param params table
---@param groups McpGroups
---@param contacts McpContact[] the enemies in sight or on radar
---@return table? result
---@return string? err
function Strength.Compare(teamID, params, groups, contacts)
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
	local enemy = gatherEnemies(teamID, contacts, x, z, radius)
	guessUnknown(enemy, own)
	local ownPower, enemyPower = getPower(own, enemy), getPower(enemy, own)
	local advantage
	if enemyPower > 0 then
		advantage = math.floor(math.min(ownPower / enemyPower * getRangeFactor(own, enemy), MAX_ADVANTAGE) * 100 + 0.5)
			/ 100
	end
	return {
		yours = describe(own),
		enemy = describe(enemy),
		advantage = advantage,
		in_sight = Spring.IsPosInLos(x, Spring.GetGroundHeight(x, z), z),
	}
end

return Strength
