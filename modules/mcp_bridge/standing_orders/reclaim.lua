local Construction = require("modules/mcp_bridge/standing_orders/construction")
local GameFacts = require("modules/mcp_bridge/game_facts")
local Troops = require("modules/mcp_bridge/standing_orders/troops")

local GAME_SPEED = Game.gameSpeed
local TRAVEL_FRAMES = 3 * GAME_SPEED -- until an order shows up in the unit's queue
local AVOID_FRAMES = 60 * GAME_SPEED -- a wreck that nobody got to
local DANGER_FRAMES = 10 * GAME_SPEED
local WRECKS_PER_TRIP = 5
local FULL = 0.95 -- fraction of storage, above which more metal is lost

---@class McpWreck
---@field featureID FeatureID
---@field x number
---@field z number

---@class McpReclaimTrip
---@field wrecks McpWreck[]
---@field frame integer

local Reclaim = {} ---@type McpStandingOrder

function Reclaim.read(params)
	local x, z = Troops.ReadPoint(params)
	if not x then
		return nil, z --[[@as string]]
	elseif type(params.radius) ~= "number" or params.radius <= 0 then
		return nil, "radius must be a positive number"
	end
	return { x = x, z = z, radius = params.radius, trips = {}, avoidUntil = {} }
end

function Reclaim.start() end

---@param troops McpTroops
---@param order table
---@return McpWreck[] wrecks that nobody is on the way to
local function getWrecks(troops, order)
	local isTaken = {}
	for _, trip in pairs(order.trips) do
		for _, wreck in ipairs(trip.wrecks) do
			isTaken[wreck.featureID] = true
		end
	end
	local wrecks = {}
	for _, featureID in ipairs(Spring.GetFeaturesInCylinder(order.x, order.z, order.radius)) do
		local metal = Spring.GetFeatureResources(featureID) or 0
		if metal > 0 and not isTaken[featureID] and troops.frame >= (order.avoidUntil[featureID] or 0) then
			local x, _, z = Spring.GetFeaturePosition(featureID)
			if Troops.IsInBounds(troops.orders, x, z) then
				wrecks[#wrecks + 1] = { featureID = featureID, x = x, z = z }
			end
		end
	end
	return wrecks
end

---@param troops McpTroops
---@param order table
local function checkTrips(troops, order)
	for unitID, trip in pairs(table.copy(order.trips)) do
		local isOver = Spring.GetUnitTeam(unitID) ~= troops.teamID or Spring.GetUnitIsDead(unitID)
		if not isOver and troops.frame - trip.frame >= TRAVEL_FRAMES then
			isOver = Spring.GetUnitCurrentCommand(unitID) ~= CMD.RECLAIM
			for _, wreck in ipairs(isOver and trip.wrecks or {}) do
				if Spring.ValidFeatureID(wreck.featureID) then
					order.avoidUntil[wreck.featureID] = troops.frame + AVOID_FRAMES
				end
			end
		end
		if isOver then
			order.trips[unitID] = nil
		end
	end
end

---@param troops McpTroops
---@param order table
---@param wrecks McpWreck[] loses those that the trip takes, and those in danger
---@param builderID UnitID
---@return McpWreck[] trip
local function planTrip(troops, order, wrecks, builderID)
	local x, _, z = Spring.GetUnitPosition(builderID)
	local trip = {}
	while wrecks[1] and #trip < WRECKS_PER_TRIP do
		local wreck = math.getClosestPosition(x, z, wrecks) --[[@as McpWreck]]
		table.removeFirst(wrecks, wreck)
		if Construction.IsDangerous(troops.teamID, wreck.x, wreck.z) then
			order.avoidUntil[wreck.featureID] = troops.frame + DANGER_FRAMES
		else
			trip[#trip + 1] = wreck
			x, z = wreck.x, wreck.z
		end
	end
	return trip
end

---@param unitType McpUnitType
---@return boolean
local function canReclaim(unitType)
	return unitType.canReclaim and unitType.isMobile
end

function Reclaim.tick(troops, order)
	checkTrips(troops, order)
	local metal, storage = GameFacts.GetResource(troops.teamID, "metal")
	order.isFull = metal > storage * FULL
	if order.isFull then
		return
	end
	local builderIDs = Construction.GetFree(troops, canReclaim)
	local wrecks = builderIDs[1] and getWrecks(troops, order) or {}
	for _, builderID in ipairs(builderIDs) do
		local trip = not order.trips[builderID] and planTrip(troops, order, wrecks, builderID)
		if trip and trip[1] then
			order.trips[builderID] = { wrecks = trip, frame = troops.frame }
			troops.isTaken[builderID] = true
			for i, wreck in ipairs(trip) do
				troops.command(
					{ builderID },
					CMD.RECLAIM,
					{ Game.maxUnits + wreck.featureID },
					i > 1 and { "shift" } or nil
				)
			end
		end
	end
end

function Reclaim.stop() end

function Reclaim.isStandingBy()
	return true
end

function Reclaim.describe(troops, order)
	return {
		x = order.x,
		z = order.z,
		radius = order.radius,
		under_way = table.count(order.trips),
		wrecks_left = #getWrecks(troops, order),
		waiting_for = order.isFull and "room in the metal storage" or nil,
	}
end

return Reclaim
