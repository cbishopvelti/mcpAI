local Troops = require("modules/mcp_bridge/standing_orders/troops")

local GAME_SPEED = Game.gameSpeed
local EVERY_SECONDS = 120
local MIN_EVERY_SECONDS, MAX_EVERY_SECONDS = 30, 3600
local CELL = 1000 -- elmos, about what a scout sees around it
local AVOID_SECONDS = 300 -- a place where a scout was lost
local ARRIVED_RADIUS = 300 -- elmos

---@class McpScoutPlace
---@field x number
---@field z number
---@field seenFrame integer
---@field avoidUntil integer

local Scout = {} ---@type McpStandingOrder

---@param isInside fun(x: number, z: number): boolean
---@return McpScoutPlace[]
local function getPlaces(isInside)
	local places = {}
	for x = CELL / 2, Game.mapSizeX, CELL do
		for z = CELL / 2, Game.mapSizeZ, CELL do
			if isInside(x, z) then
				places[#places + 1] = { x = x, z = z, seenFrame = -math.huge, avoidUntil = 0 }
			end
		end
	end
	return places
end

function Scout.read(params)
	local every = params.every or EVERY_SECONDS
	if type(every) ~= "number" or every < MIN_EVERY_SECONDS or every > MAX_EVERY_SECONDS then
		return nil, string.format("every must be %d to %d seconds", MIN_EVERY_SECONDS, MAX_EVERY_SECONDS)
	end
	local order = { every = every, targets = {} }
	if params.x == nil and params.z == nil and params.radius == nil then
		order.places = getPlaces(function()
			return true
		end)
		return order
	end
	local x, z = Troops.ReadPoint(params)
	if not x then
		return nil, z --[[@as string]]
	elseif type(params.radius) ~= "number" or params.radius <= 0 then
		return nil, "radius must be a positive number, or leave out x, z and radius for the whole map"
	end
	order.x, order.z, order.radius = x, z, params.radius
	order.places = getPlaces(function(placeX, placeZ)
		return math.distance2dSquared(placeX, placeZ, x, z) <= params.radius * params.radius
	end)
	if not order.places[1] then
		order.places = { { x = x, z = z, seenFrame = -math.huge, avoidUntil = 0 } }
	end
	return order
end

function Scout.start(troops)
	Troops.CallTogether(troops)
end

---@param troops McpTroops
---@param order table
---@return McpScoutPlace[] places that no scout is on its way to
local function getStalePlaces(troops, order)
	local isTarget = {}
	for _, place in pairs(order.targets) do
		isTarget[place] = true
	end
	return table.filterArray(order.places, function(place)
		return not isTarget[place]
			and troops.frame >= place.avoidUntil
			and troops.frame - place.seenFrame >= order.every * GAME_SPEED
	end)
end

function Scout.tick(troops, order)
	for _, place in ipairs(order.places) do
		if Spring.IsPosInLos(place.x, Spring.GetGroundHeight(place.x, place.z), place.z) then
			place.seenFrame = troops.frame
		end
	end
	local scouts = Troops.GetReady(troops)
	local targets = {}
	for _, scout in ipairs(scouts) do
		local target = order.targets[scout.unitID]
		if target and target.seenFrame ~= troops.frame then
			targets[scout.unitID] = target
			-- some places cannot be reached, or are never in sight
			if Troops.NeedsSending(troops, scout, 0, target.x, target.z) then
				target.seenFrame, targets[scout.unitID] = troops.frame, nil
			end
		end
	end
	order.targets = targets

	local stale = getStalePlaces(troops, order)
	for _, scout in ipairs(scouts) do
		if not targets[scout.unitID] then
			local x, _, z = Spring.GetUnitPosition(scout.unitID)
			scout.home = scout.home or { x = x, z = z }
			local place = math.getClosestPosition(x, z, stale) --[[@as McpScoutPlace?]]
			if place then
				table.removeFirst(stale, place)
				targets[scout.unitID] = place
				scout.isAtHome = false
				Troops.Send(troops, { scout }, CMD.MOVE, place.x, place.z)
			elseif scout.isAtHome == false then
				scout.isAtHome = true
				Troops.Send(troops, { scout }, CMD.MOVE, scout.home.x, scout.home.z)
			elseif Troops.NeedsSending(troops, scout, ARRIVED_RADIUS, scout.home.x, scout.home.z) then
				Troops.Send(troops, { scout }, CMD.MOVE, scout.home.x, scout.home.z)
			end
		end
	end
end

function Scout.stop() end

function Scout.isStandingBy(member)
	return not member.isReleased
end

function Scout.onDestroyed(troops, order, unitID)
	local target = order.targets[unitID]
	if target then
		target.avoidUntil = troops.frame + AVOID_SECONDS * GAME_SPEED
		order.targets[unitID] = nil
	end
end

function Scout.describe(troops, order)
	return {
		x = order.x,
		z = order.z,
		radius = order.radius,
		every = order.every,
		under_way = table.count(order.targets),
		places = #order.places,
		overdue = #getStalePlaces(troops, order),
	}
end

return Scout
