-- Read-only methods of the MCP bridge. README.md in this folder specifies the params and results.
-- Runs in the gadget's unsynced half, inside CallAsTeam, so the engine tells only what the team may see.
-- What only LuaUI knows comes from the Mcp* functions that widgets/api_mcp_bridge.lua registers.

local IdleUnits = require("modules/mcp_bridge/idle_units")
local areas = require("modules/mcp_bridge/areas")
local buildPlaces = require("modules/mcp_bridge/build_places")
local enemyMemory = require("modules/mcp_bridge/enemy_memory")
local gameFacts = require("modules/mcp_bridge/game_facts")
local guide = require("modules/mcp_bridge/guide")
local missiles = require("modules/mcp_bridge/missiles")
local orderNames = require("modules/mcp_bridge/order_names")
local overview = require("modules/mcp_bridge/overview")
local reach = require("modules/mcp_bridge/reach")
local teams = require("modules/mcp_bridge/teams")
local unitBlocking = require("common/unitBlocking")
local unitKinds = require("modules/mcp_bridge/unit_kinds")
local userFirestate = require("modules/custom_firestate_defs")
local waiting = require("modules/mcp_bridge/waiting")

local LIST_UNITS_LIMIT = 100
local LIST_UNITS_LIMIT_MAX = 500
local LIST_FEATURES_LIMIT = 50
local LIST_FEATURES_LIMIT_MAX = 500
local BUILD_RADIUS = 600
local BUILD_RADIUS_MAX = 2000

local SCOPES = { own = true, ally = true, enemy = true }
local UNIT_DETAILS = { areas = true, ids = true, units = true }
local FEATURE_DETAILS = { areas = true, features = true }
local KINDS = { builder = true, factory = true, combat = true, building = true, economy = true }

-- `visible_enemies` counts the ones known only from radar under this key.
local UNKNOWN_UNIT = "unknown"

-- Orders whose single param is a unit, or a feature numbered after the units.
local TARGET_ORDERS = {
	attack = true,
	guard = true,
	load = true,
	capture = true,
	repair = true,
	reclaim = true,
	resurrect = true,
	dgun = true,
}

local FIRE_STATES = {
	[userFirestate.HOLD_FIRE] = "hold_fire",
	[userFirestate.DEFEND] = "defend",
	[userFirestate.RETURN_FIRE] = "return_fire",
	[userFirestate.FIRE_AT_WILL] = "fire_at_will",
	[userFirestate.FIRE_AT_ALL] = "fire_at_all",
}

local MOVE_STATES = { [0] = "hold_position", [1] = "maneuver", [2] = "roam" }

local spGetFactoryCommands = Spring.GetFactoryCommands
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitHealth = Spring.GetUnitHealth
local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitTeam = Spring.GetUnitTeam

local getKind = unitKinds.GetKind
local getTechLevel = gameFacts.GetTechLevel
local isIdle = IdleUnits.IsFree

--------------------------------------------------------------------------------
-- Helpers ---------------------------------------------------------------------

---@param value number
---@return number
local function round(value)
	if value % 1 == 0 then
		return value
	end
	return math.floor(value * 100 + 0.5) / 100
end

-- Finer than an elmo changes no order, and costs tokens in every row.
---@param coordinate number
---@return integer
local function toElmos(coordinate)
	return math.floor(coordinate + 0.5)
end

---@param ownTeamID TeamID
---@param teamID TeamID
---@return "self"|"ally"|"enemy"
local function getRelation(ownTeamID, teamID)
	if teamID == ownTeamID then
		return "self"
	end
	return Spring.AreTeamsAllied(ownTeamID, teamID) and "ally" or "enemy"
end

---@param unitDefID UnitDefID
---@return string title
---@return string description
local function getText(unitDefID)
	return Script.LuaUI.McpGetUnitText(unitDefID)
end

---@param unitDefIDs UnitDefID[]
---@return string[]
local function getUnitNames(unitDefIDs)
	local names = {}
	for i, unitDefID in ipairs(unitDefIDs) do
		names[i] = UnitDefs[unitDefID].name
	end
	return names
end

---What a builder may build at present: tech, terrain and modoptions can block some of its options.
---@param teamID TeamID
---@param unitDefID UnitDefID
---@return UnitDefID[]
local function getBuildOptions(teamID, unitDefID)
	local options = UnitDefs[unitDefID].buildOptions
	local blocked = unitBlocking.getBlockedUnitDefs(teamID, options)
	local blockedForBuilder = unitBlocking.getBuilderBlockedUnitDefs(teamID)[unitDefID] or {}
	local allowed = {}
	for _, option in ipairs(options) do
		if not blocked[option] and not blockedForBuilder[option] then
			allowed[#allowed + 1] = option
		end
	end
	return allowed
end

--------------------------------------------------------------------------------
-- Params ----------------------------------------------------------------------

---@param params table
---@param key string
---@param default number?
---@param minimum number?
---@param maximum number? a larger value is lowered to it
---@return number? value
---@return string? err
local function readNumber(params, key, default, minimum, maximum)
	local value = params[key]
	if value == nil then
		return default
	elseif type(value) ~= "number" then
		return nil, ("`%s` must be a number"):format(key)
	elseif minimum and value < minimum then
		return nil, ("`%s` must be at least %g"):format(key, minimum)
	end
	return maximum and math.min(value, maximum) or value
end

---@class MCPArea
---@field x number
---@field z number
---@field radius number

---@param params table
---@return MCPArea? area nil when the params name none
---@return string? err
local function readArea(params)
	local x, z, radius = params.x, params.z, params.radius
	if x == nil and z == nil and radius == nil then
		return nil
	elseif type(x) ~= "number" or type(z) ~= "number" or type(radius) ~= "number" or radius < 0 then
		return nil, "`x`, `z` and `radius` must be given together, as numbers in elmos"
	end
	return { x = x, z = z, radius = radius }
end

---@param params table
---@param key string
---@param allowed table<string, true>
---@param default string?
---@return string? value
---@return string? err
local function readChoice(params, key, allowed, default)
	local value = params[key]
	if value == nil then
		return default
	elseif not allowed[value] then
		return nil, ("`%s` must be one of: %s"):format(key, table.concat(table.sortedKeys(allowed), ", "))
	end
	return value
end

---@param params table
---@return UnitDefID? unitDefID
---@return string? err
local function readUnitType(params)
	local name = params.name
	if type(name) ~= "string" then
		return nil, "`name` must be a unit's internal name, as list_units gives"
	end
	local unitDef = UnitDefNames[name]
	if not unitDef then
		return nil, ("There is no unit type `%s`. Use an internal name, as list_units gives"):format(name)
	end
	return unitDef.id
end

---@param params table
---@return UnitID? unitID
---@return string? err
local function readVisibleUnit(params)
	local unitID = params.unit_id
	if type(unitID) ~= "number" or unitID < 0 or unitID % 1 ~= 0 then
		return nil, "`unit_id` must be a unit ID, as list_units returns them"
	elseif not spGetUnitTeam(unitID) or not spGetUnitPosition(unitID) then
		return nil, ("Unit %d is not visible or does not exist"):format(unitID)
	end
	return unitID
end

--------------------------------------------------------------------------------
-- Orders ----------------------------------------------------------------------

---@param command Command
---@param isFactoryQueue boolean
---@return table
local function describeOrder(command, isFactoryQueue)
	local params = command.params
	local count = #params
	local order = { command = orderNames.Get(command.id, isFactoryQueue) } ---@type table<string, any>
	if command.id < 0 then
		order.name = UnitDefs[-command.id].name
		if isFactoryQueue then
			order.count = 1
			return order
		end
		order.facing = params[4]
	end
	-- Five params are a target and the area it was picked from.
	if TARGET_ORDERS[order.command] and (count == 1 or count == 5) then
		if params[1] >= Game.maxUnits then
			order.feature_id = params[1] - Game.maxUnits
		else
			order.target_id = params[1]
		end
	elseif count >= 3 then
		order.x, order.z = toElmos(params[1]), toElmos(params[3])
		if count == 4 and command.id >= 0 then
			order.radius = round(params[4])
		end
	end
	return order
end

---@param unitID UnitID
---@param isFactory boolean
---@return table[]? orders nil when the team may not see them
local function getOrders(unitID, isFactory)
	local queue = isFactory and spGetFactoryCommands(unitID, -1) or Spring.GetUnitCommands(unitID, -1)
	if not queue then
		return nil
	end
	local orders = {}
	for _, command in ipairs(queue) do
		local order = describeOrder(command, isFactory)
		local previous = orders[#orders]
		if isFactory and command.id == CMD.STOP then
			-- what the engine leaves in the place of a unit that was taken off the queue
		elseif order.count and previous and previous.name == order.name then
			previous.count = previous.count + 1
		else
			orders[#orders + 1] = order
		end
	end
	return orders
end

--------------------------------------------------------------------------------
-- Units -----------------------------------------------------------------------

---@param ownTeamID TeamID
---@param unitID UnitID
---@return table
local function describeUnit(ownTeamID, unitID)
	local teamID = spGetUnitTeam(unitID)
	local unitDefID = spGetUnitDefID(unitID)
	local x, _, z = spGetUnitPosition(unitID)
	local isOwn = teamID == ownTeamID
	local row = { unit_id = unitID, x = toElmos(x), z = toElmos(z) } ---@type table<string, any>
	if not isOwn then
		row.team_id = teamID
	end
	if not unitDefID then
		row.radar = true
		return row
	end
	row.name = UnitDefs[unitDefID].name
	local health, maxHealth, _, _, buildProgress = spGetUnitHealth(unitID)
	if health and maxHealth > 0 and health < maxHealth then
		row.health = round(math.max(health / maxHealth, 0))
	end
	if buildProgress and buildProgress < 1 then
		row.build_progress = round(buildProgress)
	end
	if isOwn then
		row.order = orderNames.GetCurrent(unitID, getKind(unitDefID) == "factory")
	end
	return row
end

---@param memory McpMemory
---@return table
local function describeMemory(memory)
	local unitDef = UnitDefs[memory.defID]
	local isArmed = unitDef.maxWeaponRange > 0 and getKind(memory.defID) ~= "building"
	return {
		unit_id = memory.unitID,
		name = unitDef.name,
		max_range = isArmed and round(unitDef.maxWeaponRange) or nil,
		x = toElmos(memory.x),
		z = toElmos(memory.z),
		last_seen = math.floor(memory.frame / Game.gameSpeed),
	}
end

---@param ownTeamID TeamID
---@param scope string
---@return UnitID[]
local function getUnitsInScope(ownTeamID, scope)
	if scope == "own" then
		return Spring.GetTeamUnits(ownTeamID)
	end
	local gaiaTeamID = Spring.GetGaiaTeamID()
	local isInScope = {} ---@type table<TeamID, boolean>
	for _, teamID in ipairs(Spring.GetTeamList()) do
		isInScope[teamID] = teamID ~= gaiaTeamID and getRelation(ownTeamID, teamID) == scope
	end
	local units = {}
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		if isInScope[spGetUnitTeam(unitID)] then
			units[#units + 1] = unitID
		end
	end
	return units
end

---Keeps the entries inside the area, nearest first, or all of them by ID without one.
---@generic T
---@param ids T[]
---@param area MCPArea?
---@param getPosition fun(id: T): number?, number?, number?
---@return T[]
local function selectInArea(ids, area, getPosition)
	local selected = {}
	if not area then
		for i, id in ipairs(ids) do
			selected[i] = id
		end
		table.sort(selected)
		return selected
	end
	local distances = {}
	for _, id in ipairs(ids) do
		local x, _, z = getPosition(id)
		local distance = x and math.distance2dSquared(x, z, area.x, area.z)
		if distance and distance <= area.radius * area.radius then
			selected[#selected + 1] = id
			distances[id] = distance
		end
	end
	table.sort(selected, function(a, b)
		if distances[a] ~= distances[b] then
			return distances[a] < distances[b]
		end
		return a < b
	end)
	return selected
end

---@generic T
---@param ids T[]
---@param limit number
---@param describe fun(id: T): table
---@return table[] rows
---@return true? truncated
local function describeUpTo(ids, limit, describe)
	local rows = {}
	for i = 1, math.min(#ids, limit) do
		rows[i] = describe(ids[i])
	end
	return rows, #ids > limit or nil
end

--------------------------------------------------------------------------------
-- Unit types ------------------------------------------------------------------

---For an extractor, the yield of an average spot on this map; nil where it depends on the placement.
---@param unitDef UnitDef
---@return number?
local function getMetalMake(unitDef)
	local spots = gameFacts.IsExtractor(unitDef) and Script.LuaUI.McpGetSpots()
	local worth
	if spots and spots.metal[1] then
		worth = 0.0
		for _, spot in ipairs(spots.metal) do
			worth = worth + spot.worth / #spots.metal
		end
	end
	return gameFacts.GetMetalMake(unitDef, worth)
end

---@param unitDef UnitDef
---@return boolean
local function targetsAir(unitDef)
	for _, weapon in ipairs(unitDef.weapons) do
		if unitKinds.IsGun(WeaponDefs[weapon.weaponDef]) and gameFacts.HitsAircraft(weapon.onlyTargets) then
			return true
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- Methods ---------------------------------------------------------------------

---@type table<string, fun(teamID: TeamID, params: table): table?, string?>
local queries = {}

---@param teamID TeamID
---@param resource "metal"|"energy"
---@return table
local function describeResource(teamID, resource)
	local current, storage, pull, income, expense = gameFacts.GetResource(teamID, resource)
	return {
		current = round(current or 0),
		storage = round(storage or 0),
		income = round(income or 0),
		expense = round(expense or 0),
		pull = round(pull or 0),
	}
end

function queries.get_summary(teamID)
	local ownUnits, visibleEnemies = {}, {}
	local idleBuilders, idleFactories, pausedFactories = {}, {}, {}
	local underConstruction = 0

	for _, unitID in ipairs(Spring.GetTeamUnits(teamID)) do
		local unitDefID = spGetUnitDefID(unitID)
		if spGetUnitIsBeingBuilt(unitID) then
			underConstruction = underConstruction + 1
		elseif unitDefID then
			local name = UnitDefs[unitDefID].name
			ownUnits[name] = (ownUnits[name] or 0) + 1
			if getKind(unitDefID) == "factory" and waiting.IsWaiting(unitID) then
				pausedFactories[#pausedFactories + 1] = unitID
			elseif unitKinds.NeedsOrders(unitDefID) and isIdle(unitID, unitDefID) then
				local idleUnits = getKind(unitDefID) == "factory" and idleFactories or idleBuilders
				idleUnits[#idleUnits + 1] = unitID
			end
		end
	end

	for _, unitID in ipairs(getUnitsInScope(teamID, "enemy")) do
		local unitDefID = spGetUnitDefID(unitID)
		local name = unitDefID and UnitDefs[unitDefID].name or UNKNOWN_UNIT
		visibleEnemies[name] = (visibleEnemies[name] or 0) + 1
	end

	local rememberedEnemies = {}
	for _, memory in ipairs(enemyMemory.GetUnseen(teamID)) do
		local name = UnitDefs[memory.defID].name
		rememberedEnemies[name] = (rememberedEnemies[name] or 0) + 1
	end

	local frame = Spring.GetGameFrame()
	local speed, _, paused = Spring.GetGameSpeed()
	local _, _, windStrength = gameFacts.GetWind()
	return {
		frame = frame,
		time = round(frame / Game.gameSpeed),
		paused = paused,
		speed = round(speed),
		started = frame > 0,
		over = Spring.IsGameOver(),
		team_id = teamID,
		faction = teams.GetFaction(teamID),
		metal = describeResource(teamID, "metal"),
		energy = describeResource(teamID, "energy"),
		own_units = ownUnits,
		under_construction = underConstruction,
		idle_builders = idleBuilders,
		idle_factories = idleFactories,
		paused_factories = pausedFactories,
		visible_enemies = visibleEnemies,
		remembered_enemies = rememberedEnemies,
		wind = round(windStrength),
		missiles = missiles.CountReady(Spring.GetTeamUnits(teamID)),
	}
end

---@param teamID TeamID
---@param spots McpSpot[]
---@param isMetal boolean
---@return table<string, integer[][]> positions by who holds them: free, own, ally or enemy
local function describeSpots(teamID, spots, isMetal)
	local byHolder = {}
	local memories = spots[1] and enemyMemory.GetUnseen(teamID) or {}
	for _, spot in ipairs(spots) do
		local occupantID = buildPlaces.GetSpotOccupant(spot, isMetal)
		local relation = occupantID and getRelation(teamID, spGetUnitTeam(occupantID))
			or buildPlaces.IsRemembered(memories, spot, isMetal) and "enemy"
			or "free"
		local holder = relation == "self" and "own" or relation
		byHolder[holder] = byHolder[holder] or {}
		table.insert(byHolder[holder], { toElmos(spot.x), toElmos(spot.z) })
	end
	return byHolder
end

function queries.get_guide(teamID)
	return guide.Get(teamID)
end

function queries.get_map(teamID)
	local spots = Script.LuaUI.McpGetSpots()
	if not spots then
		return nil, buildPlaces.SPOTS_UNKNOWN
	end
	local _, _, minGround, maxGround = Spring.GetGroundExtremes()
	local startX, _, startZ = Spring.GetTeamStartPosition(teamID)
	local hasStart = startX and startX > 0 and startZ > 0
	local metalSpots = describeSpots(teamID, spots.metal, true)
	local geoSpots = describeSpots(teamID, spots.geo, false)
	local claimable = {}
	for _, byHolder in ipairs({ metalSpots, geoSpots }) do
		table.append(claimable, byHolder.free or {})
		table.append(claimable, byHolder.enemy or {})
	end
	local windMin, windMax = gameFacts.GetWind()
	return {
		name = Game.mapName,
		width = Game.mapSizeX,
		height = Game.mapSizeZ,
		min_ground = round(minGround),
		max_ground = round(maxGround),
		water = minGround < 0 and not gameFacts.HasLava() and not gl.GetMapRendering("voidWater"),
		wind_min = round(windMin),
		wind_max = round(windMax),
		tidal = round(Game.tidal),
		start_position = hasStart and { x = toElmos(startX), z = toElmos(startZ) } or nil,
		metal_map = spots.isMetalMap or nil,
		metal_spots = metalSpots,
		geo_spots = geoSpots,
		reach = reach.Describe(teamID, claimable),
	}
end

function queries.get_overview(teamID)
	return overview.GetOverview(teamID)
end

---@param enemies McpEnemyGroups? of the client; a script has none
function queries.get_path(teamID, params, enemies)
	local unitID, err = readVisibleUnit(params)
	if not unitID then
		return nil, err
	elseif spGetUnitTeam(unitID) ~= teamID then
		return nil, ("Unit %d is not yours"):format(unitID)
	elseif type(params.x) ~= "number" or type(params.z) ~= "number" then
		return nil, "`x` and `z` must be numbers in elmos"
	end
	return overview.GetPath(teamID, unitID, params.x, params.z, enemies)
end

function queries.list_teams(ownTeamID)
	local gaiaTeamID = Spring.GetGaiaTeamID()
	local rows = {}
	for _, teamID in ipairs(Spring.GetTeamList()) do
		if teamID ~= gaiaTeamID then
			local _, _, isDead, hasAI, _, allyTeamID = Spring.GetTeamInfo(teamID, false)
			local luaAI = Spring.GetTeamLuaAI(teamID)
			rows[#rows + 1] = {
				team_id = teamID,
				ally_team_id = allyTeamID,
				relation = getRelation(ownTeamID, teamID),
				faction = teams.GetFaction(teamID),
				is_ai = hasAI or (luaAI ~= nil and luaAI ~= ""),
				dead = isDead,
				name = teams.GetName(teamID),
			}
		end
	end
	return { teams = rows }
end

function queries.list_units(teamID, params)
	local scope, scopeError = readChoice(params, "scope", SCOPES, "own")
	local kind, kindError = readChoice(params, "kind", KINDS)
	local detail, detailError = readChoice(params, "detail", UNIT_DETAILS, "areas")
	local limit, limitError = readNumber(params, "limit", LIST_UNITS_LIMIT, 1, LIST_UNITS_LIMIT_MAX)
	local area, areaError = readArea(params)
	local err = scopeError or kindError or detailError or limitError or areaError
	local filterDefID
	if not err and params.name ~= nil then
		filterDefID, err = readUnitType(params)
	end
	if err then
		return nil, err
	end

	local matches = {}
	local function add(id, unitDefID)
		if
			(not filterDefID or unitDefID == filterDefID)
			and (not kind or (unitDefID and getKind(unitDefID) == kind))
		then
			matches[#matches + 1] = id
		end
	end
	for _, unitID in ipairs(getUnitsInScope(teamID, scope)) do
		add(unitID, spGetUnitDefID(unitID))
	end
	local remembered = {} ---@type table<UnitID, McpMemory>
	if scope == "enemy" then
		for _, memory in ipairs(enemyMemory.GetUnseen(teamID)) do
			remembered[memory.unitID] = memory
			add(memory.unitID, memory.defID)
		end
	end
	matches = selectInArea(matches, area, function(unitID)
		local memory = remembered[unitID]
		if memory then
			return memory.x, memory.y, memory.z
		end
		return spGetUnitPosition(unitID)
	end)
	local isByArea = detail ~= "units"
	local units, truncated = describeUpTo(matches, isByArea and #matches or limit, function(unitID)
		return remembered[unitID] and describeMemory(remembered[unitID]) or describeUnit(teamID, unitID)
	end)
	if not isByArea then
		return { units = units, total = #matches, truncated = truncated }
	end
	local rows, areasTruncated = areas.DescribeUnits(units, {
		isOwn = scope == "own",
		withIDs = detail == "ids",
		isNearestFirst = area ~= nil,
		limit = limit,
	})
	return {
		areas = rows,
		remembered_armed = areas.DescribeArmed(units),
		total = #matches,
		truncated = areasTruncated,
	}
end

function queries.get_unit(teamID, params)
	local unitID, err = readVisibleUnit(params)
	if not unitID then
		return nil, err
	end

	local unit = describeUnit(teamID, unitID)
	local unitDefID = spGetUnitDefID(unitID)
	if not unitDefID then
		return unit
	end
	unit.title = getText(unitDefID)
	local _, maxHealth = spGetUnitHealth(unitID)
	unit.max_health = maxHealth and round(maxHealth)

	local relation = getRelation(teamID, unit.team_id or teamID)
	if relation == "enemy" then
		return unit
	end
	unit.missiles = missiles.GetState(unitID)
	local priority = gameFacts.GetPriority(unitID)
	unit.priority = priority ~= "normal" and priority or nil
	unit.orders = getOrders(unitID, getKind(unitDefID) == "factory")
	local states = Spring.GetUnitStates(unitID)
	if states then
		unit.fire_state = FIRE_STATES[userFirestate.getUnitUserFirestate(unitID)]
		unit.move_state = MOVE_STATES[states.movestate]
		unit["repeat"] = states["repeat"]
	end
	if relation == "self" and UnitDefs[unitDefID].buildOptions[1] then
		unit.build_options = getUnitNames(getBuildOptions(teamID, unitDefID))
	end
	return unit
end

function queries.get_unit_type(_teamID, params)
	local unitDefID, err = readUnitType(params)
	if not unitDefID then
		return nil, err
	end

	local unitDef = UnitDefs[unitDefID]
	local metalMake = getMetalMake(unitDef)
	local title, description = getText(unitDefID)
	return {
		name = unitDef.name,
		title = title,
		description = description,
		metal_cost = round(unitDef.metalCost),
		energy_cost = round(unitDef.energyCost),
		build_time = round(unitDef.buildTime),
		health = round(unitDef.health),
		speed = round(unitDef.speed),
		sight = round(unitDef.sightDistance),
		radar = round(unitDef.radarDistance),
		build_power = round(unitDef.buildSpeed),
		build_range = round(unitDef.buildDistance),
		metal_make = metalMake and round(metalMake),
		energy_make = round(gameFacts.GetEnergyMake(unitDef)),
		max_range = round(unitDef.maxWeaponRange),
		dps = round(unitKinds.GetDamagePerSecond(unitDef)),
		targets_air = targetsAir(unitDef),
		missile = missiles.DescribeType(unitDefID),
		kind = getKind(unitDefID),
		tech_level = getTechLevel(unitDef),
		footprint = { x = unitDef.xsize * Game.squareSize, z = unitDef.zsize * Game.squareSize },
		build_options = getUnitNames(unitDef.buildOptions),
	}
end

function queries.list_build_options(teamID, params)
	local unitID, err = readVisibleUnit(params)
	if not unitID then
		return nil, err
	end
	local unitDefID = spGetUnitDefID(unitID)
	if spGetUnitTeam(unitID) ~= teamID then
		return nil, ("Unit %d is not yours. get_unit_type lists what a unit type builds"):format(unitID)
	elseif not UnitDefs[unitDefID].buildOptions[1] then
		return nil, ("Unit %d (%s) cannot build anything"):format(unitID, UnitDefs[unitDefID].name)
	end

	local options = {}
	for i, optionDefID in ipairs(getBuildOptions(teamID, unitDefID)) do
		local optionDef = UnitDefs[optionDefID]
		options[i] = {
			name = optionDef.name,
			title = getText(optionDefID) --[[@as string]],
			kind = getKind(optionDefID),
			metal_cost = round(optionDef.metalCost),
			energy_cost = round(optionDef.energyCost),
			tech_level = getTechLevel(optionDef),
		}
	end
	return { options = options }
end

function queries.find_build_position(teamID, params)
	local unitDefID, nameError = readUnitType(params)
	local radius, radiusError = readNumber(params, "radius", BUILD_RADIUS, 0, BUILD_RADIUS_MAX)
	local facing, facingError = readNumber(params, "facing", 0, 0)
	if nameError or radiusError or facingError then
		return nil, nameError or radiusError or facingError
	elseif facing > 3 or facing % 1 ~= 0 then
		return nil, "`facing` must be 0, 1, 2 or 3"
	end
	local area, areaError = readArea({ x = params.x, z = params.z, radius = radius })
	if not area then
		return nil, areaError
	end
	local unitDef = UnitDefs[unitDefID]
	if (unitDef.speed or 0) > 0 then
		return nil, ("%s is not a building. Factories produce it"):format(unitDef.name)
	end

	local position, err = buildPlaces.Find(teamID, unitDefID, area, facing)
	if not position then
		return nil, err
	end
	return { x = toElmos(position.x), z = toElmos(position.z), facing = facing }
end

---@param featureID FeatureID
---@return string? unitName
local function getResurrectable(featureID)
	local unitName = Spring.GetFeatureResurrect(featureID)
	return unitName ~= "" and unitName or nil
end

---@param featureID FeatureID
---@return table
local function describeFeature(featureID)
	local x, _, z = Spring.GetFeaturePosition(featureID)
	local metal, _, energy = Spring.GetFeatureResources(featureID)
	return {
		feature_id = featureID,
		name = FeatureDefs[Spring.GetFeatureDefID(featureID)].name,
		x = toElmos(x),
		z = toElmos(z),
		metal = round(metal or 0),
		energy = round(energy or 0),
		resurrectable = getResurrectable(featureID),
	}
end

function queries.list_features(_teamID, params)
	local limit, limitError = readNumber(params, "limit", LIST_FEATURES_LIMIT, 1, LIST_FEATURES_LIMIT_MAX)
	local area, areaError = readArea(params)
	local detail, detailError = readChoice(params, "detail", FEATURE_DETAILS, "areas")
	if limitError or areaError or detailError then
		return nil, limitError or areaError or detailError
	end

	local matches = {}
	for _, featureID in ipairs(Spring.GetAllFeatures()) do
		local metal, _, energy = Spring.GetFeatureResources(featureID)
		local isUseful = (metal or 0) > 0 or (energy or 0) > 0 or getResurrectable(featureID)
		if isUseful then
			matches[#matches + 1] = featureID
		end
	end
	matches = selectInArea(matches, area, Spring.GetFeaturePosition)
	if detail == "areas" then
		local features = describeUpTo(matches, #matches, describeFeature)
		local rows, areasTruncated = areas.DescribeFeatures(features, { isNearestFirst = area ~= nil, limit = limit })
		return { areas = rows, total = #matches, truncated = areasTruncated }
	end
	local features, truncated = describeUpTo(matches, limit, describeFeature)
	return { features = features, total = #matches, truncated = truncated }
end

return queries
