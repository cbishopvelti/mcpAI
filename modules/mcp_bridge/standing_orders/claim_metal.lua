local Construction = require("modules/mcp_bridge/standing_orders/construction")
local Queries = require("modules/mcp_bridge/queries")
local Reach = require("modules/mcp_bridge/reach")
local Troops = require("modules/mcp_bridge/standing_orders/troops")

local AVOID_FRAMES = 60 * Game.gameSpeed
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
	return { defID = unitDef.id, x = x, z = z, radius = params.radius, claims = {}, avoidUntil = {}, isDone = false }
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

---@param troops McpTroops
---@param order table
---@return McpSpot[] spots that nobody has, has begun on, or was driven from lately
local function getOpenSpots(troops, order)
	local isBegun = {}
	for _, claim in ipairs(order.claims) do
		isBegun[getKey(claim.spot)] = true
	end
	local known = Script.LuaUI.McpGetSpots()
	return table.filterArray(known and known.metal or {}, function(spot)
		local key = getKey(spot)
		return not isBegun[key]
			and troops.frame >= (order.avoidUntil[key] or 0)
			and math.distance2dSquared(spot.x, spot.z, order.x, order.z) <= order.radius * order.radius
			and not isClaimed(troops.teamID, spot, order.defID)
	end)
end

---@param troops McpTroops
---@param order table
---@param openSpots McpSpot[] loses the spot that is claimed, and those that cannot be
---@param builderID UnitID
---@return boolean hasWork
---@return integer outOfReach how many spots the builder does not get to
local function claimNearest(troops, order, openSpots, builderID)
	local unitX, _, unitZ = Spring.GetUnitPosition(builderID)
	local reached = table.filterArray(openSpots, function(spot)
		return Reach.CanBuildAt(builderID, spot.x, spot.z)
	end)
	local outOfReach = #openSpots - #reached
	while reached[1] do
		local spot = math.getClosestPosition(unitX, unitZ, reached) --[[@as McpSpot]]
		table.removeFirst(reached, spot)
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
			return true, outOfReach
		end
	end
	return false, outOfReach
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

-- Without a spot left, a builder needs other work, so it counts as idle.
function ClaimMetal.isStandingBy(_, order)
	return not order.isDone
end

function ClaimMetal.describe(troops, order)
	return {
		name = Troops.GetDefType(order.defID).name,
		x = order.x,
		z = order.z,
		radius = order.radius,
		under_way = #order.claims,
		open_spots = #getOpenSpots(troops, order),
		out_of_reach = order.outOfReach,
	}
end

return ClaimMetal
