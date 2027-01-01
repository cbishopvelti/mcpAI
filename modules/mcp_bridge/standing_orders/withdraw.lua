-- Pulls the whole group back when it would lose to the enemies in front of it, and keeps it from going to such a fight.
-- `retreat` looks at each unit by itself, so an army feeds itself into a stronger one with it.

local Troops = require("modules/mcp_bridge/standing_orders/troops")

local BELOW, MAX_BELOW = 0.7, 10 -- advantage, as compare_strength gives it
local ATTACK_FACTOR = 1.25 -- times `below`, for going to a fight, so that a group does not go back and forth
local TICKS_BEFORE = 2 -- in a row, three of them in a second, because enemies come into sight one by one
local HOME_RADIUS = 600 -- elmos; one that fights this near to the place has nowhere better to go
local ENOUGH_THERE = 0.8 -- of the units, because one may be stuck
local MAX_FRAMES = 180 * Game.gameSpeed
local SAME_PLACE = 1000 -- elmos
local TELL_FRAMES = 120 * Game.gameSpeed

local Withdraw = {} ---@type McpStandingOrder|table

function Withdraw.read(params)
	local below = params.below or BELOW
	if type(below) ~= "number" or below <= 0 or below > MAX_BELOW then
		return nil, "below must be an advantage above 0 and up to " .. MAX_BELOW
	end
	local x, z = Troops.ReadPoint(params)
	if not x then
		return nil, z --[[@as string]]
	end
	return { below = below, x = x, z = z, weakTicks = 0 }
end

---@param troops McpTroops
---@param order table
local function endWithdrawal(troops, order)
	order.beganFrame, order.weakTicks = nil, 0
	for _, member in ipairs(troops.members) do
		if member.withdraw == "away" then
			member.withdraw, member.sentFrame = nil, nil
		end
	end
end

function Withdraw.start(troops, order)
	endWithdrawal(troops, order)
end

function Withdraw.stop(troops, order)
	endWithdrawal(troops, order)
end

---The members that go with the group: not those that retreat, nor those that a person ordered, nor those that the client
---ordered away from a withdrawal, or to go through with an attack.
---@param troops McpTroops
---@return McpGroupMember[]
local function getFollowers(troops)
	return table.filterArray(troops.members, function(member)
		return not member.retreat
			and not member.evade
			and member.withdraw ~= "overruled"
			and not (member.direct and member.direct.isByPerson)
			and not troops.isCommitted(member.unitID)
			and Troops.GetType(member.unitID).isMobile
	end)
end

---@param members McpGroupMember[]
---@return UnitID[]
local function getUnitIDs(members)
	local unitIDs = {}
	for i, member in ipairs(members) do
		unitIDs[i] = member.unitID
	end
	return unitIDs
end

---@param troops McpTroops
---@param order table
---@param action "withdrew"|"held"
---@param count integer
---@param odds McpOdds
---@param x number
---@param z number
local function tell(troops, order, action, count, odds, x, z)
	local isGoing = action == "withdrew"
	troops.tell({
		event = "outmatched",
		action = action,
		count = count,
		advantage = odds.advantage,
		enemies = odds.enemies,
		x = math.floor(x),
		z = math.floor(z),
		to_x = isGoing and math.floor(order.x) or nil,
		to_z = isGoing and math.floor(order.z) or nil,
	})
end

---@param troops McpTroops
---@param order table
---@param followers McpGroupMember[]
local function goOn(troops, order, followers)
	local radius = Troops.GetCrowdRadius(#followers)
	local called, there = {}, 0
	for _, member in ipairs(followers) do
		if member.withdraw ~= "away" then -- it joined, or came back from a retreat
			member.withdraw, member.direct, member.sentFrame = "away", nil, nil
		end
		if Troops.GetDistance(member.unitID, order.x, order.z) <= radius then
			there = there + 1
		elseif Troops.NeedsSending(troops, member, radius, order.x, order.z) then
			called[#called + 1] = member
		end
	end
	if there >= #followers * ENOUGH_THERE or troops.frame - order.beganFrame >= MAX_FRAMES then
		endWithdrawal(troops, order)
	else
		Troops.Send(troops, called, CMD.MOVE, order.x, order.z)
	end
end

function Withdraw.tick(troops, order)
	local followers = getFollowers(troops)
	if order.beganFrame then
		goOn(troops, order, followers)
		return
	end
	local unitIDs = getUnitIDs(followers)
	local x, z = troops.findFront(unitIDs)
	if not x or math.distance2dSquared(x, z, order.x, order.z) <= HOME_RADIUS * HOME_RADIUS then
		order.weakTicks = 0
		return
	end
	local odds = troops.assess(unitIDs, x, z)
	if not odds.advantage or odds.advantage >= order.below then
		order.weakTicks = 0
		return
	end
	order.weakTicks = order.weakTicks + 1
	if order.weakTicks < TICKS_BEFORE then
		return
	end
	order.beganFrame = troops.frame
	for _, member in ipairs(followers) do
		member.withdraw, member.direct, member.isReleased = "away", nil, false
	end
	Troops.Send(troops, followers, CMD.MOVE, order.x, order.z)
	tell(troops, order, "withdrew", #followers, odds, x, z)
end

---Whether the group is strong enough to go to a fight there. Always so without this standing order.
---@param troops McpTroops
---@param members McpGroupMember[] those that would go
---@param x number
---@param z number
---@return boolean
function Withdraw.MayAttack(troops, members, x, z)
	local order = troops.orders.withdraw
	if not order or not members[1] then
		return true
	end
	local odds = troops.assess(getUnitIDs(members), x, z, true)
	if not odds.advantage or odds.advantage >= order.below * ATTACK_FACTOR then
		order.held = nil
		return true
	end
	local held = order.held
	local isKnown = held
		and troops.frame - held.frame < TELL_FRAMES
		and math.distance2dSquared(x, z, held.x, held.z) <= SAME_PLACE * SAME_PLACE
	if not isKnown then
		order.held = { x = x, z = z, frame = troops.frame }
		tell(troops, order, "held", #members, odds, x, z)
	end
	order.held.advantage = odds.advantage
	return false
end

function Withdraw.isStandingBy(member)
	return member.withdraw == "away"
end

function Withdraw.describe(troops, order)
	local away = table.filterArray(troops.members, function(member)
		return member.withdraw == "away"
	end)
	return {
		below = order.below,
		x = order.x,
		z = order.z,
		withdrawing = #away,
		waiting_for = order.held and string.format("Too strong enemies: advantage %.2f", order.held.advantage) or nil,
	}
end

return Withdraw
