-- Turns members back that leave an area, whoever sent them out: the client's own orders too, but not a person's.

local Troops = require("modules/mcp_bridge/standing_orders/troops")

local GAME_SPEED = Game.gameSpeed
local RESEND_FRAMES = 10 * GAME_SPEED
local REPORT_FRAMES = 60 * GAME_SPEED -- of one unit that keeps being sent out
local WAY_IN = 0.8 -- of the radius, so that it does not go all the way to the middle

local StayWithin = {} ---@type McpStandingOrder

function StayWithin.read(params)
	local x, z = Troops.ReadPoint(params)
	if not x then
		return nil, z --[[@as string]]
	elseif type(params.radius) ~= "number" or params.radius <= 0 then
		return nil, "radius must be a positive number"
	end
	return { x = x, z = z, radius = params.radius }
end

function StayWithin.start() end

---@param troops McpTroops
---@param order table
---@param member McpGroupMember
local function sendBack(troops, order, member)
	local x, _, z = Spring.GetUnitPosition(member.unitID)
	local scale = order.radius * WAY_IN / Troops.GetDistance(member.unitID, order.x, order.z)
	if member.turnedBackFrame and troops.isIdle(member.unitID) then
		scale = 0 -- it did not get to the nearest place, which may be a cliff
	end
	member.turnedBackFrame = troops.frame
	Troops.Send(troops, { member }, CMD.MOVE, order.x + (x - order.x) * scale, order.z + (z - order.z) * scale)
	if troops.frame >= (member.quietUntil or 0) then
		member.quietUntil = troops.frame + REPORT_FRAMES
		troops.report("stay_within", Troops.GetType(member.unitID).name, x, z)
	end
end

function StayWithin.tick(troops, order)
	for _, member in ipairs(troops.members) do
		local isWithPerson = member.direct and member.direct.isByPerson
		local isAway = member.retreat == "away" or member.withdraw == "away"
		if isAway or isWithPerson or not Troops.GetType(member.unitID).isMobile then
			member.turnedBackFrame = nil
		elseif Troops.IsUnitInBounds(troops.orders, member.unitID) then
			if troops.isIdle(member.unitID) then
				member.turnedBackFrame = nil
			end
		else
			if member.turnedBackFrame and (member.orderedFrame or 0) > member.turnedBackFrame then
				member.turnedBackFrame = nil
			end
			if not member.turnedBackFrame or troops.frame - member.turnedBackFrame >= RESEND_FRAMES then
				sendBack(troops, order, member)
			end
		end
	end
end

function StayWithin.stop(troops)
	for _, member in ipairs(troops.members) do
		member.turnedBackFrame, member.quietUntil = nil, nil
	end
end

-- Its members may be given any work inside.
function StayWithin.isStandingBy()
	return false
end

function StayWithin.describe(troops, order)
	local outside = table.filterArray(troops.members, function(member)
		return not Troops.IsUnitInBounds(troops.orders, member.unitID)
	end)
	return { x = order.x, z = order.z, radius = order.radius, outside = #outside }
end

return StayWithin
