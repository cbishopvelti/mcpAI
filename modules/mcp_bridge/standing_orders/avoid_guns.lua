local EnemyMemory = require("modules/mcp_bridge/enemy_memory")
local Troops = require("modules/mcp_bridge/standing_orders/troops")
local UnitKinds = require("modules/mcp_bridge/unit_kinds")

local MIN_RANGE = 800 -- elmos, which leaves out light turrets that an army just runs over
-- The longest guns reach most of the map, and nobody would go anywhere.
local MAX_RANGE = 2500
local MARGIN = 150 -- elmos, for how far a unit gets between two looks and until it stops
local TRAVEL_FRAMES = 2 * Game.gameSpeed -- until an order shows up in the unit's queue
local COMMANDS_READ = 5
local ASSAULTS = { [CMD.FIGHT] = true, [CMD.ATTACK] = true, [CMD.AREA_ATTACK] = true, [CMD.MANUALFIRE] = true }

local AvoidGuns = {} ---@type McpStandingOrder

function AvoidGuns.read(params)
	local minRange = params.min_range or MIN_RANGE
	if type(minRange) ~= "number" or minRange <= 0 or minRange > MAX_RANGE then
		return nil, "min_range must be a number up to " .. MAX_RANGE
	end
	return { minRange = minRange }
end

function AvoidGuns.start() end

---@param teamID TeamID
---@param order table
---@return { memory: McpMemory, reach: number }[] guns
local function getGuns(teamID, order)
	local guns = {}
	for _, memory in ipairs(EnemyMemory.GetAll(teamID)) do
		local range = UnitKinds.GetSurfaceRange(UnitDefs[memory.defID])
		if range >= order.minRange and range <= MAX_RANGE then
			guns[#guns + 1] = { memory = memory, reach = range + MARGIN }
		end
	end
	return guns
end

---@param guns { memory: McpMemory, reach: number }[]
---@param x number
---@param z number
---@return { memory: McpMemory, reach: number }? gun
local function findGun(guns, x, z)
	for _, gun in ipairs(guns) do
		if math.distance2dSquared(x, z, gun.memory.x, gun.memory.z) <= gun.reach * gun.reach then
			return gun
		end
	end
end

---Whether the unit's orders are to fight at a place within the gun's reach, and not just to pass by.
---@param unitID UnitID
---@param gun { memory: McpMemory, reach: number }
---@return boolean
local function isAssault(unitID, gun)
	for _, command in ipairs(Spring.GetUnitCommands(unitID, COMMANDS_READ) or {}) do
		-- a unit on its way attacks what it meets with an internal order
		if ASSAULTS[command.id] and not command.options.internal then
			local x, z = command.params[1], command.params[3]
			if not z then
				local _
				x, _, z = Spring.GetUnitPosition(x)
			end
			if z and math.distance2dSquared(x, z, gun.memory.x, gun.memory.z) <= gun.reach * gun.reach then
				return true
			end
		end
	end
	return false
end

---@param member McpGroupMember
---@param gun { memory: McpMemory, reach: number }
---@return number x
---@return number z
local function getWayOut(member, gun)
	if member.safeX then
		return member.safeX, member.safeZ --[[@as number]]
	end
	local x, _, z = Spring.GetUnitPosition(member.unitID)
	local offsetX, offsetZ = x - gun.memory.x, z - gun.memory.z
	local distance = math.max(math.sqrt(offsetX * offsetX + offsetZ * offsetZ), 1)
	local scale = (gun.reach + MARGIN) / distance
	return math.clamp(gun.memory.x + offsetX * scale, 0, Game.mapSizeX),
		math.clamp(gun.memory.z + offsetZ * scale, 0, Game.mapSizeZ)
end

---@param troops McpTroops
---@param guns { memory: McpMemory, reach: number }[]
---@param member McpGroupMember
local function keepOut(troops, guns, member)
	local unitID = member.unitID
	local x, _, z = Spring.GetUnitPosition(unitID)
	local gun = findGun(guns, x, z)
	if not gun then
		member.safeX, member.safeZ = x, z
		return
	end
	local orderedFrame = math.max(member.sentFrame or 0, member.orderedFrame or 0)
	if troops.frame - orderedFrame < TRAVEL_FRAMES then
		return
	end
	local isOnWayOut = member.heldBy and not troops.isIdle(unitID)
	if isOnWayOut or isAssault(unitID, gun) then
		return
	end
	local isNew = member.heldBy ~= gun.memory.unitID
	Troops.Send(troops, { member }, CMD.MOVE, getWayOut(member, gun))
	member.heldBy = gun.memory.unitID
	if isNew then
		troops.report("avoid_guns", Troops.GetDefType(gun.memory.defID).name, gun.memory.x, gun.memory.z)
	end
end

function AvoidGuns.tick(troops, order)
	local guns = getGuns(troops.teamID, order)
	for _, member in ipairs(troops.members) do
		if member.heldBy and not EnemyMemory.Get(troops.teamID, member.heldBy) then
			member.heldBy = nil
		end
		local unitType = Troops.GetType(member.unitID)
		local isWithPerson = member.direct and member.direct.isByPerson
		local isLeaving = member.retreat or member.withdraw or member.evade
		local isExempt = isLeaving or isWithPerson or troops.isCommitted(member.unitID)
		if unitType.isMobile and not unitType.canFly and not isExempt then
			keepOut(troops, guns, member)
		end
	end
end

function AvoidGuns.stop(troops)
	for _, member in ipairs(troops.members) do
		member.heldBy, member.safeX, member.safeZ = nil, nil, nil
	end
end

function AvoidGuns.isStandingBy()
	return false
end

function AvoidGuns.describe(troops, order)
	local held = table.filterArray(troops.members, function(member)
		return member.heldBy ~= nil
	end)
	return { min_range = order.minRange, guns = #getGuns(troops.teamID, order), held = #held }
end

return AvoidGuns
