local Construction = require("modules/mcp_bridge/standing_orders/construction")
local Queries = require("modules/mcp_bridge/queries")
local Reach = require("modules/mcp_bridge/reach")
local Troops = require("modules/mcp_bridge/standing_orders/troops")

local AVOID_FRAMES = 60 * Game.gameSpeed
-- Whoever killed a builder is often still there, and out of sight.
local DEATH_FRAMES = 180 * Game.gameSpeed
local DEATH_RADIUS = 800 -- elmos
local TURRET_OFFSET = 120 -- elmos from the spot, on the side away from the team's start
local TURRET_RADIUS = 300 -- elmos around the spot, in which one turret is enough
local SPOT_RADIUS = 100 -- elmos

---@class McpMetalClaim: McpConstructionSite
---@field spot McpSpot

local ClaimMetal = {} ---@type McpStandingOrder

function ClaimMetal.read(params)
	local unitDef = type(params.name) == "string" and UnitDefNames[params.name]
	if not unitDef or not Troops.GetDefType(unitDef.id).extractsMetal then
		return nil, "name must be a metal extractor"
	end
	local x, z = Troops.ReadPoint(params)
	if not x then
		return nil, z --[[@as string]]
	elseif type(params.radius) ~= "number" or params.radius <= 0 then
		return nil, "radius must be a positive number"
	end
	local spots = Script.LuaUI.McpGetSpots()
	if spots and spots.isMetalMap then
		return nil, "This map has metal everywhere, so there are no spots to claim"
	end
	local turretDef
	if params.turret ~= nil then
		turretDef = type(params.turret) == "string" and UnitDefNames[params.turret]
		local turretType = turretDef and Troops.GetDefType(turretDef.id)
		if not turretType or turretType.isMobile or turretType.range <= 0 then
			return nil, "turret must be an armed building"
		end
	end
	return {
		defID = unitDef.id,
		turretID = turretDef and turretDef.id,
		x = x,
		z = z,
		radius = params.radius,
		claims = {},
		avoidUntil = {},
		deaths = {},
		deadlyUntil = {},
		isDone = false,
	}
end

function ClaimMetal.start() end

---@param teamID TeamID
---@param spot McpSpot
---@param unitDefID UnitDefID
---@return boolean
local function isClaimed(teamID, spot, unitDefID)
	for _, unitID in ipairs(Spring.GetUnitsInCylinder(spot.x, spot.z, Game.extractorRadius)) do
		local occupantDefID = Spring.GetUnitDefID(unitID)
		if
			occupantDefID
			and Troops.GetDefType(occupantDefID).extractsMetal
			and (occupantDefID == unitDefID or not Spring.AreTeamsAllied(Spring.GetUnitTeam(unitID), teamID))
		then
			return true
		end
	end
	return false
end

---@param spot McpSpot
---@return string
local function getKey(spot)
	return spot.x .. ":" .. spot.z
end

---@param order table
---@param spot McpSpot
---@param frame integer
---@return boolean isDeadly whether an enemy killed a builder near there lately
local function isDeadly(order, spot, frame)
	return frame < (order.deadlyUntil[getKey(spot)] or 0)
		or table.any(order.deaths, function(death)
			return frame < death.untilFrame
				and math.distance2dSquared(death.x, death.z, spot.x, spot.z) <= DEATH_RADIUS * DEATH_RADIUS
		end)
end

---@param troops McpTroops
---@param order table
---@return McpSpot[] spots that nobody has, has begun on, or was driven from lately
---@return integer deadly how many more there would be without the builders lost near them
local function getOpenSpots(troops, order)
	local isBegun = {}
	for _, claim in ipairs(order.claims) do
		isBegun[getKey(claim.spot)] = true
	end
	local known = Script.LuaUI.McpGetSpots()
	local deadly = 0
	local openSpots = table.filterArray(known and known.metal or {}, function(spot)
		local key = getKey(spot)
		local isOpen = not isBegun[key]
			and troops.frame >= (order.avoidUntil[key] or 0)
			and math.distance2dSquared(spot.x, spot.z, order.x, order.z) <= order.radius * order.radius
			and Troops.IsInBounds(troops.orders, spot.x, spot.z)
			and not isClaimed(troops.teamID, spot, order.defID)
		if isOpen and isDeadly(order, spot, troops.frame) then
			deadly = deadly + 1
			return false
		end
		return isOpen
	end)
	return openSpots, deadly
end

---@param teamID TeamID
---@param spot McpSpot
---@param turretID UnitDefID
---@return boolean
local function hasTurret(teamID, spot, turretID)
	return table.any(Spring.GetUnitsInCylinder(spot.x, spot.z, TURRET_RADIUS), function(unitID)
		return Spring.GetUnitDefID(unitID) == turretID and Spring.AreTeamsAllied(Spring.GetUnitTeam(unitID), teamID)
	end)
end

---Has the builder go on with a turret beside the extractor that it was just sent to build.
---@param troops McpTroops
---@param order table
---@param spot McpSpot
---@param builderID UnitID
local function queueTurret(troops, order, spot, builderID)
	local turretID = order.turretID
	if
		not turretID
		or not Troops.GetType(builderID).buildable[turretID]
		or hasTurret(troops.teamID, spot, turretID)
	then
		return
	end
	local x, z = spot.x, spot.z
	local startX, _, startZ = Spring.GetTeamStartPosition(troops.teamID)
	if startX and startX >= 0 then
		local distance = math.max(math.sqrt(math.distance2dSquared(startX, startZ, x, z)), 1)
		x = math.min(math.max(x + (x - startX) / distance * TURRET_OFFSET, 0), Game.mapSizeX)
		z = math.min(math.max(z + (z - startZ) / distance * TURRET_OFFSET, 0), Game.mapSizeZ)
	end
	local position = Queries.find_build_position(
		troops.teamID,
		{ name = Troops.GetDefType(turretID).name, x = x, z = z, radius = TURRET_RADIUS }
	)
	if position then
		local site = { defID = turretID, x = position.x, z = position.z, facing = position.facing or 0 }
		Construction.Queue(troops, site, builderID)
	end
end

---@param troops McpTroops
---@param order table
---@param openSpots McpSpot[] loses the spot that is claimed, and those that cannot be
---@param builderID UnitID
---@return boolean hasWork
---@return integer outOfReach how many spots the builder does not get to
local function claimNearest(troops, order, openSpots, builderID)
	while true do
		local spot = Reach.GetNearestPlace(builderID, openSpots)
		if not spot then
			return false, #openSpots
		end
		table.removeFirst(openSpots, spot)
		local position = Queries.find_build_position(troops.teamID, {
			name = Troops.GetDefType(order.defID).name,
			x = spot.x,
			z = spot.z,
			radius = SPOT_RADIUS,
		})
		if position and not Construction.IsDangerous(troops.teamID, spot.x, spot.z) then
			local claim =
				{ spot = spot, defID = order.defID, x = position.x, z = position.z, facing = position.facing or 0 }
			order.claims[#order.claims + 1] = claim
			Construction.Order(troops, claim, builderID)
			troops.report("claim_metal", Troops.GetDefType(order.defID).name, position.x, position.z)
			queueTurret(troops, order, spot, builderID)
			return true, 0
		end
	end
end

function ClaimMetal.tick(troops, order)
	order.claims = table.filterArray(order.claims, function(claim)
		if Construction.CheckBuilder(troops, claim) then
			-- A builder that finished its extractor ends up here too, and its spot is then taken.
			order.avoidUntil[getKey(claim.spot)] = troops.frame + AVOID_FRAMES
		end
		return claim.builderID ~= nil
	end)
	local builderIDs = Construction.GetFreeBuilders(troops, order.defID)
	if not builderIDs[1] then
		return
	end
	local openSpots = getOpenSpots(troops, order)
	order.isDone, order.outOfReach = false, nil
	for _, builderID in ipairs(builderIDs) do
		local hasWork, outOfReach = claimNearest(troops, order, openSpots, builderID)
		if not hasWork then
			order.isDone = true
			order.outOfReach = outOfReach > 0 and math.min(outOfReach, order.outOfReach or outOfReach) or nil
		end
	end
end

function ClaimMetal.stop() end

function ClaimMetal.onDestroyed(troops, order, unitID, damageID)
	local unitType = Troops.GetType(unitID)
	local isBuilder = unitType.isMobile and next(unitType.buildable) ~= nil
	if damageID or not isBuilder or Spring.GetUnitIsBeingBuilt(unitID) then
		return -- not by an enemy, or it was still in its factory
	end
	local x, _, z = Spring.GetUnitPosition(unitID)
	local untilFrame = troops.frame + DEATH_FRAMES
	order.deaths = table.filterArray(order.deaths, function(death)
		return troops.frame < death.untilFrame
	end)
	table.insert(order.deaths, { x = x, z = z, untilFrame = untilFrame })
	for _, claim in ipairs(order.claims) do
		if claim.builderID == unitID then
			order.deadlyUntil[getKey(claim.spot)] = untilFrame -- it may have died on the way
		end
	end
end

-- Without a spot left, a builder needs other work, so it counts as idle.
function ClaimMetal.isStandingBy(_, order)
	return not order.isDone
end

function ClaimMetal.describe(troops, order)
	local openSpots, deadly = getOpenSpots(troops, order)
	return {
		name = Troops.GetDefType(order.defID).name,
		turret = order.turretID and Troops.GetDefType(order.turretID).name or nil,
		x = order.x,
		z = order.z,
		radius = order.radius,
		under_way = #order.claims,
		open_spots = #openSpots,
		deadly_spots = deadly > 0 and deadly or nil,
		out_of_reach = order.outOfReach,
	}
end

return ClaimMetal
