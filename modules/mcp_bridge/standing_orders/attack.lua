local Troops = require("modules/mcp_bridge/standing_orders/troops")
local Withdraw = require("modules/mcp_bridge/standing_orders/withdraw")

local MAX_COUNT = 500

local Attack = {} ---@type McpStandingOrder

function Attack.read(params)
	local count = params.count
	if type(count) ~= "number" or count % 1 ~= 0 or count < 1 or count > MAX_COUNT then
		return nil, "count must be a whole number from 1 to " .. MAX_COUNT
	end
	local x, z = Troops.ReadPoint(params)
	if not x then
		return nil, z --[[@as string]]
	end
	local targetX, targetZ = Troops.ReadPoint(params, "target_x", "target_z")
	if not targetX then
		return nil, targetZ --[[@as string]]
	end
	for _, key in ipairs({ "together", "commit" }) do
		if params[key] ~= nil and type(params[key]) ~= "boolean" then
			return nil, key .. " must be true or false"
		end
	end
	return {
		count = count,
		x = x,
		z = z,
		targetX = targetX,
		targetZ = targetZ,
		isRepeated = params["repeat"] == true,
		isLoose = params.together == false,
		isCommitted = params.commit == true,
		radius = Troops.GetCrowdRadius(count),
	}
end

Attack.start = Troops.CallTogether

---@param troops McpTroops
---@param order table
---@return McpGroupMember[] gathered
---@return McpGroupMember[] coming
local function sortByArrival(troops, order)
	local gathered, coming = {}, {}
	for _, member in ipairs(Troops.GetReady(troops)) do
		local hasArrived = Troops.GetDistance(member.unitID, order.x, order.z) <= order.radius
		local list = hasArrived and gathered or coming
		list[#list + 1] = member
	end
	return gathered, coming
end

function Attack.tick(troops, order)
	local gathered, coming = sortByArrival(troops, order)
	if #gathered < order.count or not Withdraw.MayAttack(troops, gathered, order.targetX, order.targetZ) then
		table.append(gathered, coming)
		local called = table.filterArray(gathered, function(member)
			return Troops.NeedsSending(troops, member, order.radius, order.x, order.z)
		end)
		Troops.Send(troops, called, CMD.MOVE, order.x, order.z)
		return
	end

	if not order.isRepeated then
		table.append(gathered, coming)
	end
	for _, member in ipairs(gathered) do
		member.isReleased = true
		troops.report("attack_when_gathered", Troops.GetType(member.unitID).name, order.targetX, order.targetZ)
	end
	Troops.Send(troops, gathered, CMD.FIGHT, order.targetX, order.targetZ, not order.isLoose, order.isCommitted)
	if not order.isRepeated then
		troops.finish("attack_when_gathered", "The group attacks")
	end
end

function Attack.stop() end

function Attack.isStandingBy(member)
	return not member.isReleased
end

function Attack.describe(troops, order)
	local gathered, coming = sortByArrival(troops, order)
	return {
		count = order.count,
		x = order.x,
		z = order.z,
		target_x = order.targetX,
		target_z = order.targetZ,
		["repeat"] = order.isRepeated,
		together = not order.isLoose,
		commit = order.isCommitted or nil,
		gathered = #gathered,
		on_the_way = #coming,
	}
end

return Attack
