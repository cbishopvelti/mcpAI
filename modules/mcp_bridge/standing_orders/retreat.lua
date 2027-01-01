local Troops = require("modules/mcp_bridge/standing_orders/troops")

local BELOW, UNTIL = 0.3, 0.9 -- fractions of full health
local ARRIVED_RADIUS = 400 -- elmos

local Retreat = {} ---@type McpStandingOrder

function Retreat.read(params)
	local below, till = params.below or BELOW, params["until"] or UNTIL
	if type(below) ~= "number" or type(till) ~= "number" or below <= 0 or below >= till or till > 1 then
		return nil, "below and until must be fractions of full health, and below the lower one"
	end
	local x, z = Troops.ReadPoint(params)
	if not x then
		return nil, z --[[@as string]]
	end
	return { below = below, till = till, x = x, z = z }
end

function Retreat.start(troops)
	for _, member in ipairs(troops.members) do
		if member.retreat == "away" then
			member.sentFrame = nil
		end
	end
end

---To where the group waits, or else to the member nearest to the middle of the rest.
---@param troops McpTroops
---@param recovered McpGroupMember[]
local function rejoin(troops, recovered)
	if not recovered[1] or troops.orders.attack_when_gathered or troops.orders.defend then
		return
	end
	local rest, sumX, sumZ = {}, 0, 0
	for _, member in ipairs(troops.members) do
		if not member.retreat and not table.contains(recovered, member) and Troops.GetType(member.unitID).isMobile then
			local x, _, z = Spring.GetUnitPosition(member.unitID)
			rest[#rest + 1] = { x = x, z = z }
			sumX, sumZ = sumX + x, sumZ + z
		end
	end
	local target = rest[1] and math.getClosestPosition(sumX / #rest, sumZ / #rest, rest)
	if target then
		Troops.Send(troops, recovered, CMD.FIGHT, target.x, target.z)
	end
end

function Retreat.tick(troops, order)
	local leaving, recovered = {}, {}
	for _, member in ipairs(troops.members) do
		local unitID = member.unitID
		local health, maxHealth = Spring.GetUnitHealth(unitID)
		local fraction = health / maxHealth
		if member.retreat and fraction >= order.till then
			if member.retreat == "away" then
				recovered[#recovered + 1] = member
				member.isReleased, member.sentFrame = false, nil
			end
			member.retreat = nil
		elseif member.retreat == "away" then
			if Troops.NeedsSending(troops, member, ARRIVED_RADIUS, order.x, order.z) then
				leaving[#leaving + 1] = member
			end
		elseif
			not member.retreat
			and fraction < order.below
			and Troops.GetType(unitID).isMobile
			and not troops.isCommitted(unitID)
		then
			member.retreat, member.direct = "away", nil
			leaving[#leaving + 1] = member
			local x, _, z = Spring.GetUnitPosition(unitID)
			troops.report("retreat", Troops.GetType(unitID).name, x, z)
		end
	end
	Troops.Send(troops, leaving, CMD.MOVE, order.x, order.z)
	rejoin(troops, recovered)
end

function Retreat.stop(troops)
	for _, member in ipairs(troops.members) do
		if member.retreat then
			member.retreat, member.sentFrame = nil, nil
		end
	end
end

function Retreat.isStandingBy(member)
	return member.retreat == "away"
end

function Retreat.describe(troops, order)
	local away = {}
	for _, member in ipairs(troops.members) do
		if member.retreat == "away" then
			away[#away + 1] = member.unitID
		end
	end
	return { below = order.below, ["until"] = order.till, x = order.x, z = order.z, retreating = away }
end

return Retreat
