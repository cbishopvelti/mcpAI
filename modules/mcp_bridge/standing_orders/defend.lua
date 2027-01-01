local Troops = require("modules/mcp_bridge/standing_orders/troops")
local Withdraw = require("modules/mcp_bridge/standing_orders/withdraw")

local GAME_SPEED = Game.gameSpeed
local MAX_RADIUS = 5000 -- elmos
local REDIRECT_FRAMES = 3 * GAME_SPEED
local REDIRECT_DISTANCE = 300 -- elmos
local ALL_CLEAR_FRAMES = 5 * GAME_SPEED
local UNKNOWN_UNIT = "unknown"
local CALL_RADIUS = 800 -- elmos
local CALL_FRAMES = 60 * GAME_SPEED -- since the last hit
local ARRIVED_RADIUS = 400 -- elmos
local TURN_BACK_FRAMES = 10 * GAME_SPEED
local SHELLING_RADIUS = 1500 -- elmos beyond the area
local MAX_ODDS = 1.5 -- metal of those who shell to that of the group
local UNKNOWN_METAL = 100 -- of a dot on radar

---@class McpCallForHelp a builder under attack, or an enemy that shells the team from afar
---@field name string
---@field x number
---@field z number
---@field frame integer
---@field isShelling boolean?

local Defend = {} ---@type McpStandingOrder

function Defend.read(params)
	local x, z = Troops.ReadPoint(params)
	if not x then
		return nil, z --[[@as string]]
	end
	local radius = params.radius
	if type(radius) ~= "number" or radius <= 0 or radius > MAX_RADIUS then
		return nil, "radius must be a number up to " .. MAX_RADIUS
	end
	local helpRadius = params.help_radius
	if helpRadius ~= nil and (type(helpRadius) ~= "number" or helpRadius <= 0) then
		return nil, "help_radius must be a positive number"
	end
	if params.strict ~= nil and type(params.strict) ~= "boolean" then
		return nil, "strict must be true or false"
	elseif params.strict and helpRadius then
		return nil, "strict keeps the group within radius, so it does not go with help_radius"
	end
	return { x = x, z = z, radius = radius, helpRadius = helpRadius, isStrict = params.strict == true }
end

function Defend.start(troops)
	Troops.CallTogether(troops)
	for _, member in ipairs(troops.members) do
		member.isInArea, member.turnedBackFrame = nil, nil
	end
end

---@param teamID TeamID
---@param x number
---@param z number
---@param radius number
---@return UnitID? enemyID the one nearest to the middle of the area
local function findIntruder(teamID, x, z, radius)
	return (Troops.GetNearest(Troops.GetEnemies(teamID, x, z, radius), x, z))
end

---@param unitIDs UnitID[]
---@return number metal
local function getMetal(unitIDs)
	local metal = 0
	for _, unitID in ipairs(unitIDs) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		local unitDef = unitDefID and UnitDefs[unitDefID]
		if not unitDef then
			metal = metal + UNKNOWN_METAL
		elseif (unitDef.maxWeaponRange or 0) > 0 then
			metal = metal + (unitDef.metalCost or 0)
		end
	end
	return metal
end

---@param troops McpTroops
---@param order table
---@param defenders McpGroupMember[]
---@param call McpCallForHelp
---@return boolean
local function isWithinReach(troops, order, defenders, call)
	local reach = order.helpRadius
	if order.isStrict then
		return false
	elseif call.isShelling then
		reach = math.max(reach or 0, order.radius + SHELLING_RADIUS)
	end
	if not reach or math.distance2dSquared(call.x, call.z, order.x, order.z) > reach * reach then
		return false
	elseif not call.isShelling then
		return true
	end
	local own = {}
	for i, member in ipairs(defenders) do
		own[i] = member.unitID
	end
	return getMetal(Troops.GetEnemies(troops.teamID, call.x, call.z, CALL_RADIUS)) <= MAX_ODDS * getMetal(own)
end

---How far the group is from who calls for help, or nil when it does not come.
---@param troops McpTroops
---@param order table
---@param call McpCallForHelp
---@return number? distance
function Defend.GetDistanceTo(troops, order, call)
	local defenders = Troops.GetReady(troops)
	if not defenders[1] or not isWithinReach(troops, order, defenders, call) then
		return nil
	end
	local current = order.call
	if current then
		local isSame = math.distance2dSquared(call.x, call.z, current.x, current.z) <= CALL_RADIUS * CALL_RADIUS
		return isSame and 0 or nil
	elseif order.alarm then
		return nil
	end
	local sumX, sumZ = 0, 0
	for _, member in ipairs(defenders) do
		local x, _, z = Spring.GetUnitPosition(member.unitID)
		sumX, sumZ = sumX + x, sumZ + z
	end
	return math.sqrt(math.distance2dSquared(call.x, call.z, sumX / #defenders, sumZ / #defenders))
end

---Whether nobody needs the group there any more.
---@param troops McpTroops
---@param defenders McpGroupMember[]
---@param call McpCallForHelp
---@return boolean
local function isAnswered(troops, defenders, call)
	if troops.frame - call.frame >= CALL_FRAMES then
		return true
	end
	return not findIntruder(troops.teamID, call.x, call.z, CALL_RADIUS)
		and table.any(defenders, function(member)
			return Troops.GetDistance(member.unitID, call.x, call.z) <= ARRIVED_RADIUS
		end)
end

---@param troops McpTroops
---@param order table
---@param defenders McpGroupMember[]
---@return { name: string, x: number, z: number }? target what the group goes to fight, enemies in its own area first
local function findTarget(troops, order, defenders)
	local call = order.call
	if call and isAnswered(troops, defenders, call) then
		order.call, call = nil, nil
	end
	local enemyID = findIntruder(troops.teamID, order.x, order.z, order.radius)
		or call and findIntruder(troops.teamID, call.x, call.z, CALL_RADIUS)
	if enemyID then
		local x, _, z = Spring.GetUnitPosition(enemyID)
		local unitDefID = Spring.GetUnitDefID(enemyID)
		return { name = unitDefID and Troops.GetDefType(unitDefID).name or UNKNOWN_UNIT, x = x, z = z }
	end
	return call
end

---Has those that left the area drop what they chase. A new member is still on its way there, and fights what it meets.
---@param troops McpTroops
---@param order table
---@param defenders McpGroupMember[]
---@return McpGroupMember[] others that may fight
local function keepInside(troops, order, defenders)
	return table.filterArray(defenders, function(member)
		if Troops.GetDistance(member.unitID, order.x, order.z) <= order.radius then
			member.isInArea = true
			-- it goes on to where it was sent, unless there is something to fight
			if member.turnedBackFrame and (order.alarm or troops.isIdle(member.unitID)) then
				member.turnedBackFrame, member.sentFrame = nil, nil
			end
			return member.turnedBackFrame == nil
		elseif not member.isInArea then
			return true
		end
		if not member.turnedBackFrame or troops.frame - member.turnedBackFrame >= TURN_BACK_FRAMES then
			Troops.TurnBack(troops, member, order)
		end
		return false
	end)
end

function Defend.tick(troops, order)
	local defenders = Troops.GetReady(troops)
	if order.isStrict then
		defenders = keepInside(troops, order, defenders)
	end
	local target = findTarget(troops, order, defenders)
	if not target or not Withdraw.MayAttack(troops, defenders, target.x, target.z) then
		if order.alarm then
			if troops.frame - order.alarm.seenFrame < ALL_CLEAR_FRAMES then
				return
			end
			order.alarm = nil
			for _, member in ipairs(defenders) do
				member.sentFrame = nil
			end
		end
		local radius = Troops.GetCrowdRadius(#defenders)
		local called = table.filterArray(defenders, function(member)
			return Troops.NeedsSending(troops, member, radius, order.x, order.z)
		end)
		Troops.Send(troops, called, CMD.FIGHT, order.x, order.z)
		return
	end

	local x, z = target.x, target.z
	local alarm = order.alarm
	if not alarm then
		troops.report("defend", target.name, x, z)
		alarm = { x = x, z = z, beganFrame = troops.frame }
		order.alarm = alarm
	elseif math.distance2dSquared(x, z, alarm.x, alarm.z) > REDIRECT_DISTANCE * REDIRECT_DISTANCE then
		alarm.x, alarm.z, alarm.beganFrame = x, z, troops.frame
	end
	alarm.seenFrame = troops.frame
	local called = table.filterArray(defenders, function(member)
		local sentFrame = member.sentFrame or 0
		if sentFrame < alarm.beganFrame then
			return true
		end
		return not member.heldBy and troops.frame - sentFrame >= REDIRECT_FRAMES and troops.isIdle(member.unitID)
	end)
	Troops.Send(troops, called, CMD.FIGHT, x, z)
end

function Defend.stop(troops)
	for _, member in ipairs(troops.members) do
		member.isInArea, member.turnedBackFrame = nil, nil
	end
end

function Defend.isStandingBy(member)
	return not member.isReleased
end

function Defend.describe(troops, order)
	return {
		x = order.x,
		z = order.z,
		radius = order.radius,
		help_radius = order.helpRadius,
		strict = order.isStrict or nil,
		defenders = #Troops.GetReady(troops),
		fighting = order.alarm ~= nil,
	}
end

return Defend
