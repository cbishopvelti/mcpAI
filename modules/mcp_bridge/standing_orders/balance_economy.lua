local Construction = require("modules/mcp_bridge/standing_orders/construction")
local Queries = require("modules/mcp_bridge/queries")
local Troops = require("modules/mcp_bridge/standing_orders/troops")

local GAME_SPEED = Game.gameSpeed
local MAX_RADIUS = 2000 -- elmos
local LIMIT, MAX_LIMIT = 10, 100
local ENERGY_AHEAD = 30 -- seconds, because a power plant takes a while to build
local METAL_PILE = 0.6 -- fraction of storage
local PAUSE_FRAMES = 10 * GAME_SPEED -- until what was built shows in the income

local BalanceEconomy = {} ---@type McpStandingOrder

---@param name any
---@param isRight fun(unitDef: UnitDef): boolean
---@return UnitDefID?
local function readBuilding(name, isRight)
	local entry = type(name) == "string" and UnitDefNames[name]
	local unitDef = entry and UnitDefs[entry.id]
	return unitDef and (unitDef.speed or 0) == 0 and isRight(unitDef) and entry.id or nil
end

---@param unitDef UnitDef
---@return boolean
local function makesEnergy(unitDef)
	-- solar collectors have a negative upkeep instead of an output
	return unitDef.energyMake > 0 or unitDef.energyUpkeep < 0 or unitDef.windGenerator > 0 or unitDef.tidalGenerator > 0
end

---@param unitDef UnitDef
---@return boolean
local function builds(unitDef)
	return unitDef.buildSpeed > 0
end

function BalanceEconomy.read(params)
	local x, z = Troops.ReadPoint(params)
	if not x then
		return nil, z --[[@as string]]
	end
	local radius, limit = params.radius, params.limit or LIMIT
	if type(radius) ~= "number" or radius <= 0 or radius > MAX_RADIUS then
		return nil, "radius must be a number up to " .. MAX_RADIUS
	elseif type(limit) ~= "number" or limit % 1 ~= 0 or limit < 1 or limit > MAX_LIMIT then
		return nil, "limit must be a whole number from 1 to " .. MAX_LIMIT
	end
	local power = readBuilding(params.power, makesEnergy)
	local buildPower = readBuilding(params.build_power, builds)
	if params.power and not power then
		return nil, "power must be a building that makes energy, such as armsolar"
	elseif params.build_power and not buildPower then
		return nil, "build_power must be a construction turret or a factory, such as armnanotc"
	elseif not power and not buildPower then
		return nil, "Give power, build_power or both"
	end
	return {
		x = x,
		z = z,
		radius = radius,
		limit = limit,
		power = power,
		buildPower = buildPower,
		built = 0,
		nextFrame = 0,
	}
end

function BalanceEconomy.start() end

---@param teamID TeamID
---@param order table
---@return UnitDefID? unitDefID what the economy lacks
local function getNeed(teamID, order)
	local energy, _, energyPull, energyIncome = Spring.GetTeamResources(teamID, "energy")
	if energy + (energyIncome - energyPull) * ENERGY_AHEAD < 0 then
		return order.power
	end
	local metal, metalStorage, metalPull, metalIncome = Spring.GetTeamResources(teamID, "metal")
	if metal > metalStorage * METAL_PILE and metalIncome > metalPull then
		return order.buildPower
	end
end

---@param troops McpTroops
---@param order table
local function checkSite(troops, order)
	local site = order.site
	site.unitID = Construction.FindBuilding(troops.teamID, site)
	if site.unitID and not Spring.GetUnitIsBeingBuilt(site.unitID) then
		order.site, order.nextFrame, order.built = nil, troops.frame + PAUSE_FRAMES, order.built + 1
		if order.built >= order.limit then
			troops.finish("balance_economy", string.format("Built %d, which was the limit", order.built))
		end
		return
	end
	local lost = Construction.CheckBuilder(troops, site)
	if lost == "idle" or (lost and Construction.IsDangerous(troops.teamID, site.x, site.z)) then
		order.site, order.nextFrame = nil, troops.frame + PAUSE_FRAMES
	end
end

---@param troops McpTroops
---@param order table
---@param unitDefID UnitDefID
local function choosePlace(troops, order, unitDefID)
	local name = Troops.GetDefType(unitDefID).name
	local position, err =
		Queries.find_build_position(troops.teamID, { name = name, x = order.x, z = order.z, radius = order.radius })
	if not position then
		troops.finish("balance_economy", err --[[@as string]])
	elseif Construction.IsDangerous(troops.teamID, position.x, position.z) then
		order.waitingFor = "the enemies there to leave"
	else
		order.site = { defID = unitDefID, x = position.x, z = position.z, facing = position.facing, helpers = {} }
	end
end

function BalanceEconomy.tick(troops, order)
	if order.site then
		checkSite(troops, order)
	end
	local site = order.site
	local unitDefID = site and site.defID or getNeed(troops.teamID, order)
	order.waitingFor = nil
	if not unitDefID or troops.frame < order.nextFrame or order.built >= order.limit then
		return
	end
	local builderIDs = Construction.GetFreeBuilders(troops, unitDefID)
	if not builderIDs[1] then
		order.waitingFor = not (site and site.builderID) and "a free builder that can build it" or nil
		return
	elseif not site then
		choosePlace(troops, order, unitDefID)
		site = order.site
		if not site then
			return
		end
		troops.report("balance_economy", Troops.GetDefType(unitDefID).name, site.x, site.z)
	end
	for _, builderID in ipairs(builderIDs) do
		if not site.builderID then
			Construction.Order(troops, site, builderID)
		elseif not site.helpers[builderID] then
			local orderedFrame, leaderID = site.orderedFrame, site.builderID
			Construction.Order(troops, site, builderID)
			site.orderedFrame, site.builderID, site.helpers[builderID] = orderedFrame, leaderID, true
		end
	end
end

function BalanceEconomy.stop() end

function BalanceEconomy.isStandingBy()
	return true
end

function BalanceEconomy.describe(_, order)
	return {
		x = order.x,
		z = order.z,
		radius = order.radius,
		power = order.power and Troops.GetDefType(order.power).name or nil,
		build_power = order.buildPower and Troops.GetDefType(order.buildPower).name or nil,
		limit = order.limit,
		built = order.built,
		building = order.site and Troops.GetDefType(order.site.defID).name or nil,
		waiting_for = order.waitingFor,
	}
end

return BalanceEconomy
