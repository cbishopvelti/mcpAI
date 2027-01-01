-- The methods that command units. Every order is checked here, because the engine drops a bad one without a word.
-- Runs in the gadget's unsynced half, as the team that gives the orders.

local BuildPlaces = require("modules/mcp_bridge/build_places")
local BuildSites = require("modules/mcp_bridge/build_sites")
local FirstProduction = require("modules/mcp_bridge/first_production")
local Flight = require("modules/mcp_bridge/flight")
local GameFacts = require("modules/mcp_bridge/game_facts")
local Missiles = require("modules/mcp_bridge/missiles")
local OrderMessage = require("modules/mcp_bridge/order_message")
local Reach = require("modules/mcp_bridge/reach")
local Routes = require("modules/mcp_bridge/routes")
local Unfinished = require("modules/mcp_bridge/unfinished")
local UnitBlocking = require("common/unitBlocking")

local MAX_ORDERS = 100
local MAX_PRODUCE = 100
local RESUME_RADIUS = 300 -- elmos, because a building may stand beside where it was asked for
local MAX_BUILD = 20
local MAX_PRODUCTIONS = 20
local MAX_BUILD_RADIUS = 2000
local DEFAULT_BUILD_RADIUS = 600
local DEFAULT_UNLOAD_RADIUS = 100

-- What the engine adds to a factory queue for each modifier
local PRODUCE_STEPS = {
	{ count = 100, options = { "shift", "ctrl" } },
	{ count = 20, options = { "ctrl" } },
	{ count = 5, options = { "shift" } },
	{ count = 1, options = {} },
}

local FIRE_STATES = { hold_fire = 0, return_fire = 1, fire_at_will = 2 }
local MOVE_STATES = { hold_position = 0, maneuver = 1, roam = 2 }

local buildableByDefID = {} ---@type table<UnitDefID, table<UnitDefID, boolean>>
local isFactoryByDefID = {} ---@type table<UnitDefID, boolean>
for unitDefID, unitDef in pairs(UnitDefs) do
	local buildOptions = unitDef.buildOptions
	if buildOptions and #buildOptions > 0 then
		local buildable = {}
		for i = 1, #buildOptions do
			buildable[buildOptions[i]] = true
		end
		buildableByDefID[unitDefID] = buildable
	end
	isFactoryByDefID[unitDefID] = unitDef.isFactory or nil
end

---@param value any
---@return boolean
local function isInteger(value)
	return type(value) == "number" and value % 1 == 0
end

---@return number[]? position
---@return string? err
local function readPosition(order)
	local x, z = order.x, order.z
	if type(x) ~= "number" or type(z) ~= "number" then
		return nil, "x and z must be numbers"
	end
	if x < 0 or z < 0 or x > Game.mapSizeX or z > Game.mapSizeZ then
		return nil, string.format("Position is off the map, which is %d by %d", Game.mapSizeX, Game.mapSizeZ)
	end
	return { x, Spring.GetGroundHeight(x, z), z }
end

---@return number[]? area
---@return string? err
local function readArea(order, defaultRadius)
	local area, err = readPosition(order)
	if not area then
		return nil, err
	end
	local radius = order.radius or defaultRadius
	if type(radius) ~= "number" or radius <= 0 then
		return nil, "radius must be a positive number"
	end
	area[4] = radius
	return area
end

---@return UnitID[]? params
---@return string? err
local function readTarget(order)
	local targetID = order.target_id
	if not isInteger(targetID) then
		return nil, "target_id must be a unit ID"
	end
	if not Spring.GetUnitPosition(targetID) then
		return nil,
			string.format("Target %d is not visible or does not exist. An attack can take x and z instead", targetID)
	end
	return { targetID }
end

---@return integer[]? params
---@return string? err
local function readFeature(order)
	local featureID = order.feature_id
	if not isInteger(featureID) then
		return nil, "feature_id must be a feature ID"
	end
	if not Spring.GetFeaturePosition(featureID) then
		return nil, string.format("Feature %d is not visible or does not exist", featureID)
	end
	-- commands number features after the units
	return { featureID + Game.maxUnits }
end

local function readEnemyTarget(order)
	local params, err = readTarget(order)
	if params and Spring.IsUnitAllied(params[1]) then
		return nil, string.format("Target %d is on your side", params[1])
	end
	return params, err
end

---@param order table
---@param unitIDs UnitID[]
---@return number[]? params
---@return string? err
local function readManualTarget(order, unitIDs)
	for _, unitID in ipairs(unitIDs) do
		local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
		if unitDef.canManualFire then
			if order.target_id ~= nil then
				return readEnemyTarget(order)
			end
			return readPosition(order)
		end
	end
	return nil, "None of these units has a weapon for dgun. A missile silo launches with attack"
end

---@param order table
---@param unitIDs UnitID[]
---@return number[]? params
---@return string? err
local function readStockpile(order, unitIDs)
	local count = order.count
	if not isInteger(count) or count < 0 then
		return nil, "count must be a whole number from 0, how many missiles to keep"
	end
	for _, unitID in ipairs(unitIDs) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		local missile = Missiles.Get(unitDefID)
		if not missile then
			return nil, string.format("Unit %d (%s) keeps no missiles", unitID, UnitDefs[unitDefID].name)
		elseif count > missile.limit then
			return nil, string.format("%s keeps at most %d missiles", UnitDefs[unitDefID].name, missile.limit)
		end
	end
	return { count }
end

local function readFlag(order)
	if type(order.enabled) ~= "boolean" then
		return nil, "enabled must be true or false"
	end
	return { order.enabled and 1 or 0 }
end

-- The engine's command toggles, so the synced half gives it only to units that are not in this state yet.
local function readWait(order)
	if order.enabled == nil then
		return { 1 }
	end
	return readFlag(order)
end

---@return number[]? params
---@return string? err
local function readPriority(order)
	local priority = GameFacts.PRIORITIES[order.state]
	if priority then
		return { priority }
	elseif order.state == "high" then
		return nil, "This game has no priority over normal. Give the others low instead"
	end
	return nil, "state must be one of: " .. table.concat(table.sortedKeys(GameFacts.PRIORITIES), ", ")
end

---@param unitID UnitID
---@return boolean
local function hasPriority(unitID)
	return GameFacts.HasPriority(unitID, UnitDefs[Spring.GetUnitDefID(unitID)])
end

---@param states table<string, integer>
local function stateReader(states)
	local names = {}
	for name in pairs(states) do
		names[#names + 1] = name
	end
	table.sort(names)
	local err = "state must be one of: " .. table.concat(names, ", ")
	return function(order)
		local state = states[order.state]
		if not state then
			return nil, err
		end
		return { state }
	end
end

local function noParams()
	return {}
end

---@param byField table<string, fun(order: table): number[]?, string?> keyed by the field that selects the reader
---@param otherwise fun(order: table): number[]?, string?
local function firstGiven(byField, otherwise)
	return function(order)
		for field, reader in pairs(byField) do
			if order[field] ~= nil then
				return reader(order)
			end
		end
		return otherwise(order)
	end
end

---@class McpCommand
---@field id CMD
---@field read fun(order: table, unitIDs: UnitID[]): number[]?, string?
---@field isState boolean? applies at once and leaves the queue alone
---@field suits (fun(unitID: UnitID): boolean)? leaves out the units that cannot carry it out

---@type table<string, McpCommand>
local COMMANDS = {
	move = { id = CMD.MOVE, read = readPosition },
	fight = { id = CMD.FIGHT, read = readPosition },
	patrol = { id = CMD.PATROL, read = readPosition },
	attack = { id = CMD.ATTACK, read = firstGiven({ target_id = readEnemyTarget }, readPosition) },
	dgun = { id = CMD.MANUALFIRE, read = readManualTarget },
	stockpile = { id = CMD.STOCKPILE, read = readStockpile, isState = true },
	guard = { id = CMD.GUARD, read = readTarget },
	load = { id = CMD.LOAD_UNITS, read = readTarget },
	unload = {
		id = CMD.UNLOAD_UNITS,
		read = function(order)
			return readArea(order, DEFAULT_UNLOAD_RADIUS)
		end,
	},
	capture = { id = CMD.CAPTURE, read = readEnemyTarget },
	repair = { id = CMD.REPAIR, read = firstGiven({ target_id = readTarget }, readArea) },
	reclaim = { id = CMD.RECLAIM, read = firstGiven({ target_id = readTarget, feature_id = readFeature }, readArea) },
	resurrect = { id = CMD.RESURRECT, read = firstGiven({ feature_id = readFeature }, readArea) },
	wait = { id = CMD.WAIT, read = readWait, isState = true },
	self_destruct = { id = CMD.SELFD, read = noParams },
	fire_state = { id = CMD.FIRE_STATE, read = stateReader(FIRE_STATES), isState = true },
	move_state = { id = CMD.MOVE_STATE, read = stateReader(MOVE_STATES), isState = true },
	["repeat"] = { id = CMD.REPEAT, read = readFlag, isState = true },
	on_off = { id = CMD.ONOFF, read = readFlag, isState = true },
	cloak = { id = GameCMD.WANT_CLOAK, read = readFlag, isState = true },
	priority = { id = GameCMD.PRIORITY, read = readPriority, isState = true, suits = hasPriority },
}

-- The units go around enemies to these. The other commands are for fights, or follow another unit.
local SAFE_WAY = {
	move = true,
	build = true,
	repair = true,
	reclaim = true,
	resurrect = true,
	capture = true,
	load = true,
	unload = true,
}

-- What an order may ask for beyond the command, and the commands that take it.
local MANNERS = {
	together = { move = true, fight = true },
	commit = { move = true, fight = true, attack = true },
	shortest = SAFE_WAY,
}

---@param order table
---@return string? err
local function checkManners(order)
	for name, commands in pairs(MANNERS) do
		if order[name] ~= nil and type(order[name]) ~= "boolean" then
			return name .. " must be true or false"
		elseif order[name] and not commands[order.command] then
			return name .. " goes with " .. table.concat(table.sortedKeys(commands), ", ") .. " only"
		end
	end
end

---@param teamID TeamID
---@param unitIDs UnitID[]
---@param commandID integer
---@param params number[]
---@param options string[]
local function send(teamID, unitIDs, commandID, params, options)
	Spring.SendLuaRulesMsg(OrderMessage.Encode({
		teamID = teamID,
		unitIDs = unitIDs,
		commandID = commandID,
		params = params,
		options = options,
	}))
end

---@param order table one that does not go to the end of the queue
---@return string[] options
local function getReplacingOptions(order)
	return order.finish_first and { "finish" } or {}
end

---@param unitIDs UnitID[]
---@return UnitID[] factories
---@return UnitID[] others
local function splitFactories(unitIDs)
	local factories, others = {}, {}
	for _, unitID in ipairs(unitIDs) do
		local list = isFactoryByDefID[Spring.GetUnitDefID(unitID)] and factories or others
		list[#list + 1] = unitID
	end
	return factories, others
end

---Units die while the client thinks, so the others carry out the order without them.
---@return UnitID[]? living
---@return UnitID[]|string skippedOrErr the units that are dead or not the team's, or why the order is bad
local function readUnits(teamID, order)
	local unitIDs = order.unit_ids
	if type(unitIDs) ~= "table" or #unitIDs == 0 then
		return nil, "unit_ids must be a list of at least one unit ID"
	end
	local living, skipped = {}, {}
	for i = 1, #unitIDs do
		local unitID = unitIDs[i]
		if not isInteger(unitID) then
			return nil, "unit_ids must hold unit IDs"
		end
		local isLiving = Spring.GetUnitTeam(unitID) == teamID and not Spring.GetUnitIsDead(unitID)
		local list = isLiving and living or skipped
		list[#list + 1] = unitID
	end
	if #living == 0 then
		return nil, "None of these is one of your living units: " .. table.concat(skipped, ", ")
	end
	return living, skipped
end

---@return UnitDefID? unitDefID
---@return UnitID[]|string makersOrErr the units able to make it, or why there are none
local function readMakers(teamID, order, unitIDs, wantFactory)
	local unitDef = type(order.name) == "string" and UnitDefNames[order.name]
	if not unitDef then
		return nil, "Unknown unit type: " .. tostring(order.name)
	end
	-- the game drops an order for these without a word, such as for wind turbines on a map without wind
	if UnitBlocking.getBlockedUnitDefs(teamID, { unitDef.id })[unitDef.id] then
		return nil, "This match does not let you make " .. order.name
	end
	local blockedByMaker = UnitBlocking.getBuilderBlockedUnitDefs(teamID)
	local makers = {}
	for i = 1, #unitIDs do
		local makerDefID = Spring.GetUnitDefID(unitIDs[i])
		local buildable = buildableByDefID[makerDefID]
		local isBlocked = (blockedByMaker[makerDefID] or {})[unitDef.id]
		if
			buildable
			and buildable[unitDef.id]
			and not isBlocked
			and (isFactoryByDefID[makerDefID] or false) == wantFactory
		then
			makers[#makers + 1] = unitIDs[i]
		end
	end
	if #makers == 0 then
		return nil, string.format("None of these units can %s %s", wantFactory and "produce" or "build", order.name)
	end
	return unitDef.id, makers
end

---@param order table
---@param factoryDefID UnitDefID
---@return McpProduction[]? produce what the new factory is to make, nil when the order leaves it open or is bad
---@return string? err
local function readProductions(order, factoryDefID)
	local produce = order.then_produce
	if produce == nil then
		return nil
	elseif not isFactoryByDefID[factoryDefID] then
		return nil, order.name .. " is no factory, so it takes no then_produce"
	elseif type(produce) ~= "table" or #produce == 0 or #produce > MAX_PRODUCTIONS then
		return nil, "then_produce must be a list of 1 to " .. MAX_PRODUCTIONS .. " unit types"
	end
	local productions = {}
	for i, item in ipairs(produce) do
		local name = type(item) == "table" and item.name
		local unitDef = type(name) == "string" and UnitDefNames[name]
		if not unitDef or not (buildableByDefID[factoryDefID] or {})[unitDef.id] then
			return nil, ("%s cannot produce %s"):format(order.name, tostring(name))
		end
		local count = item.count or 1
		if not isInteger(count) or count < 1 or count > MAX_PRODUCE then
			return nil, "count must be a whole number from 1 to " .. MAX_PRODUCE
		end
		productions[i] = { name = name, count = count }
	end
	return productions
end

---Finds a building of this type that was begun and left, because one is cheaper to finish than two are to build.
---@param teamID TeamID
---@param unitDefID UnitDefID
---@param around MCPArea
---@param makers UnitID[]
---@param isLeaving boolean whether they give up what they are at
---@param resumed UnitID[] those that the order has already
---@param isLastResort boolean whether no other place is left. Then it may also be further off, or have a builder
---@return { x: number, z: number, facing: integer, siteID: UnitID }?
local function findUnfinished(teamID, unitDefID, around, makers, isLeaving, resumed, isLastResort)
	local isAnywhere = isLastResort or GameFacts.IsExtractor(UnitDefs[unitDefID])
	local radius = isAnywhere and around.radius or math.min(around.radius, RESUME_RADIUS)
	local siteID = Unfinished.Find(teamID, unitDefID, { x = around.x, z = around.z, radius = radius }, function(unitID)
		local x, _, z = Spring.GetUnitPosition(unitID)
		return not table.contains(resumed, unitID) and Reach.Split(makers, x, z)[1] ~= nil
	end, not isLastResort and (isLeaving and makers or {}) or nil)
	if siteID then
		local x, _, z = Spring.GetUnitPosition(siteID)
		return { x = x, z = z, facing = Spring.GetUnitBuildFacing(siteID) or 0, siteID = siteID }
	end
end

---Puts each building on the nearest legal place, because the LLM cannot see what is in the way.
---@return integer? unitCount
---@return string? err
---@return { places: integer[][], cannot_reach: UnitID[]?, resumed: UnitID[]? }? details where the buildings go, who is left out, and which of the places have an unfinished one
local function giveBuild(teamID, order, unitIDs)
	local unitDefID, makers = readMakers(teamID, order, unitIDs, false)
	if not unitDefID then
		return nil, makers --[[@as string]]
	end
	local area, err = readArea(order, DEFAULT_BUILD_RADIUS)
	if not area then
		return nil, err --[[@as string]]
	end
	local facing, count = order.facing or 0, order.count or 1
	if not isInteger(facing) or facing < 0 or facing > 3 then
		return nil, "facing must be 0, 1, 2 or 3"
	elseif not isInteger(count) or count < 1 or count > MAX_BUILD then
		return nil, "count must be a whole number from 1 to " .. MAX_BUILD
	end
	local productions, productionsErr = readProductions(order, unitDefID)
	if productionsErr then
		return nil, productionsErr
	end
	local around = { x = area[1], z = area[3], radius = math.min(area[4], MAX_BUILD_RADIUS) }

	local isLeaving = not order.queue and not order.finish_first
	local places, unable, resumed = {}, {}, {}
	for i = 1, count do
		local isReplacing = i == 1 and not order.queue
		local position =
			findUnfinished(teamID, unitDefID, around, makers --[[@as UnitID[] ]], isLeaving, resumed, false)
		local placeErr
		if not position then
			position, placeErr = BuildPlaces.Find(
				teamID,
				unitDefID,
				around,
				facing,
				isReplacing and makers or nil,
				makers --[[@as UnitID[] ]]
			)
		end
		if not position and i == 1 then
			position = findUnfinished(teamID, unitDefID, around, makers --[[@as UnitID[] ]], isLeaving, resumed, true)
		end
		if not position then
			if i == 1 then
				return nil, placeErr --[[@as string]]
			end
			break
		end
		if i == 1 then
			makers, unable = Reach.Split(makers --[[@as UnitID[] ]], position.x, position.z)
		end
		if isReplacing then
			BuildSites.Forget(makers, order.finish_first)
		end
		resumed[#resumed + 1] = position.siteID
		local x, z, siteFacing = position.x, position.z, position.facing or facing
		BuildSites.Remember(makers, { defID = unitDefID, x = x, z = z, facing = siteFacing })
		-- builders that arrive where one of this type stands unfinished go on with it
		local params = { x, Spring.GetGroundHeight(x, z), z, siteFacing }
		send(teamID, makers, -unitDefID, params, isReplacing and getReplacingOptions(order) or { "shift" })
		places[i] = { x, z }
		if isFactoryByDefID[unitDefID] then
			FirstProduction.Plan(teamID, order.name, x, z, productions)
		end
	end
	return #makers,
		nil,
		{ places = places, cannot_reach = unable[1] and unable or nil, resumed = resumed[1] and resumed or nil }
end

---@param isWaiting boolean
local function sendWait(teamID, unitIDs, isWaiting)
	send(teamID, unitIDs, CMD.WAIT, { isWaiting and 1 or 0 }, {})
end

---Puts units in a factory's queue, right behind the one under construction. They are made once, even on repeat.
---@param teamID TeamID
---@param factoryID UnitID
---@param unitDefID UnitDefID
---@param count integer
local function produceFirst(teamID, factoryID, unitDefID, count)
	local queue = Spring.GetFactoryCommands(factoryID, 1) or {}
	local isWaiting = queue[1] ~= nil and queue[1].id == CMD.WAIT
	-- a factory that waits would drop the unit under construction
	if isWaiting then
		sendWait(teamID, { factoryID }, false)
	end
	local params = { Spring.GetUnitIsBuilding(factoryID) and 1 or 0, -unitDefID, CMD.OPT_ALT + CMD.OPT_INTERNAL }
	for _ = 1, count do
		-- ctrl selects the queue of what the factory builds, and not the one that its new units get
		send(teamID, { factoryID }, CMD.INSERT, params, { "alt", "ctrl" })
	end
	if isWaiting then
		sendWait(teamID, { factoryID }, true)
	end
end

---@return integer? unitCount
---@return string? err
local function giveProduce(teamID, order, unitIDs)
	local unitDefID, makers = readMakers(teamID, order, unitIDs, true)
	if not unitDefID then
		return nil, makers --[[@as string]]
	end
	local remaining = order.count or 1
	if not isInteger(remaining) or remaining < 1 or remaining > MAX_PRODUCE then
		return nil, "count must be a whole number from 1 to " .. MAX_PRODUCE
	end
	if order.first then
		for _, factoryID in ipairs(makers) do
			produceFirst(teamID, factoryID, unitDefID, remaining)
		end
		return #makers
	end
	for _, step in ipairs(PRODUCE_STEPS) do
		while remaining >= step.count do
			send(teamID, makers, -unitDefID, {}, step.options)
			remaining = remaining - step.count
		end
	end
	return #makers
end

---@return integer unitCount
local function giveStop(teamID, order, unitIDs)
	BuildSites.Forget(unitIDs, order.finish_first)
	local factories, others = splitFactories(unitIDs)
	if factories[1] then
		-- the engine's stop leaves a factory's queue as it is, and a factory that waits goes on waiting
		sendWait(teamID, factories, false)
		send(teamID, factories, GameCMD.STOP_PRODUCTION, {}, {})
	end
	if others[1] then
		send(teamID, others, CMD.STOP, {}, getReplacingOptions(order))
	end
	return #unitIDs
end

---What the client should know when it launches a missile, because the engine only holds the order until one is ready.
---@param teamID TeamID
---@param order table
---@param unitIDs UnitID[]
---@param params number[]
---@param lastSeen McpLastSeen? of a target that is out of sight
---@return table? launch nil when none of the units launches a missile with this order
local function describeLaunch(teamID, order, unitIDs, params, lastSeen)
	local ready, progress, isNuke = nil, nil, false
	for _, unitID in ipairs(unitIDs) do
		local missile = Missiles.Get(Spring.GetUnitDefID(unitID))
		if missile and missile.launchWith == order.command then
			local state = Missiles.GetState(unitID) or { ready = 0 }
			ready = (ready or 0) + state.ready
			progress = math.max(progress or 0, state.progress or 0)
			isNuke = isNuke or missile.isNuke
		end
	end
	if not ready then
		return nil
	end
	local x, z = params[1], params[3]
	if lastSeen then
		x, z = lastSeen.x, lastSeen.z
	elseif not z then
		x, _, z = Spring.GetUnitPosition(params[1])
	end
	return {
		ready = ready,
		next_progress = ready == 0 and progress or nil,
		covered_by = isNuke and x and Missiles.FindCover(teamID, x, z) or nil,
	}
end

---@param groups McpGroups
---@return integer? unitCount
---@return string? err
---@return { lastSeen: McpLastSeen?, launch: table?, places: integer[][]?, cannot_reach: UnitID[]?, resumed: UnitID[]?, given: table? }? details
local function giveToUnits(teamID, order, unitIDs, groups)
	if order.command == "stop" then
		return giveStop(teamID, order, unitIDs)
	elseif order.command == "build" then
		return giveBuild(teamID, order, unitIDs)
	elseif order.command == "produce" then
		return giveProduce(teamID, order, unitIDs)
	end

	local command = COMMANDS[order.command]
	if not command then
		return nil, "Unknown command: " .. tostring(order.command)
	end
	-- they go to where it was, and attack it once they find it
	local lastSeen = order.command == "attack" and groups:findLastSeen(order.target_id) or nil
	local params, paramsErr
	if lastSeen then
		params = { order.target_id }
	else
		params, paramsErr = command.read(order, unitIDs)
		if not params then
			return nil, paramsErr
		end
	end
	if command.suits then
		unitIDs = table.filterArray(unitIDs, command.suits)
		if not unitIDs[1] then
			return nil, "None of these units takes " .. order.command
		end
	end
	local options = {}
	if order.queue and not command.isState then
		options = { "shift" }
	elseif not command.isState then
		options = getReplacingOptions(order)
		BuildSites.Forget(unitIDs, order.finish_first)
	end
	send(teamID, unitIDs, command.id, params, options)
	local given = {
		commandID = command.id,
		params = params,
		isQueued = order.queue == true,
		isTogether = order.together == true,
		isCommitted = order.commit == true,
	}
	local launch = describeLaunch(teamID, order, unitIDs, params, lastSeen)
	return #unitIDs, nil, { launch = launch, given = given, lastSeen = lastSeen }
end

-- With these a unit goes all the way. For the others it stops where its tools or weapons reach the target.
local GOES_THERE = { move = true, fight = true, patrol = true, guard = true, load = true, unload = true }

---@param order table one that was given
---@param places number[][]? of its buildings, or of a target out of sight
---@param unitIDs UnitID[]
---@param groups McpGroups
---@return UnitID[]? keptBack those whose standing order turns them back before they get there
local function findKeptBack(order, places, unitIDs, groups)
	local targets = places
	if not targets and order.target_id then
		local x, _, z = Spring.GetUnitPosition(order.target_id)
		targets = x and { { x, z } }
	elseif not targets and order.x and order.z then
		targets = { { order.x, order.z } }
	end
	local keptBack = table.filterArray(unitIDs, function(unitID)
		local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
		local reach = not GOES_THERE[order.command]
				and math.max(unitDef.buildDistance or 0, unitDef.maxWeaponRange or 0)
			or 0
		return table.any(targets or {}, function(target)
			return not groups:mayGo(unitID, target[1], target[2], reach)
		end)
	end)
	return keptBack[1] and keptBack or nil
end

-- Units that carry these out are never done, so their groups do not get them back by themselves.
local ENDLESS = { patrol = true, guard = true }

---@param unitIDs UnitID[]
---@param leftOut UnitID[]?
---@return UnitID[]
local function without(unitIDs, leftOut)
	if not leftOut then
		return unitIDs
	end
	local isLeftOut, rest = {}, {}
	for _, unitID in ipairs(leftOut) do
		isLeftOut[unitID] = true
	end
	for _, unitID in ipairs(unitIDs) do
		if not isLeftOut[unitID] then
			rest[#rest + 1] = unitID
		end
	end
	return rest
end

---Sends the units to places on their way, before they carry out the order that they just got.
---@param teamID TeamID
---@param detour { unitIDs: UnitID[], waypoints: number[][] }
---@param orderCount integer how many orders that was
local function takeDetour(teamID, detour, orderCount)
	for _, waypoint in ipairs(detour.waypoints) do
		-- a negative place counts from the end of the queue
		local params = { -orderCount - 1, CMD.MOVE, 0, waypoint[1], waypoint[2], waypoint[3] }
		send(teamID, detour.unitIDs, CMD.INSERT, params, { "alt" })
	end
end

---@param teamID TeamID
---@param order table one that was given
---@param places number[][]? of its buildings, or of a target out of sight
---@param unitIDs UnitID[]
---@param routes McpRoutePlan
---@param groups McpGroups
---@return table? route what the client should know of the way
local function followRoute(teamID, order, places, unitIDs, routes, groups)
	local x, z, _ = order.x, order.z, nil
	if order.target_id then
		x, _, z = Spring.GetUnitPosition(order.target_id)
	elseif order.feature_id then
		x, _, z = Spring.GetFeaturePosition(order.feature_id)
	end
	if places then
		x, z = places[1][1], places[1][2]
	end
	if not x or not z then
		return nil
	end
	local route
	if SAFE_WAY[order.command] then
		local detours
		route, detours = Routes.Check(teamID, routes, unitIDs, x, z, {
			isQueued = order.queue == true,
			isWork = order.command ~= "move",
			isShortest = order.shortest == true,
			mayGo = function(unitID, toX, toZ)
				return groups:mayGo(unitID, toX, toZ)
			end,
		})
		for _, detour in ipairs(detours) do
			takeDetour(teamID, detour, places and #places or 1)
		end
	end
	if places then
		x, z = places[#places][1], places[#places][2]
	end
	Routes.NoteEnd(routes, unitIDs, x, z)
	return route
end

---@param lastSeen McpLastSeen?
---@return { x: integer, z: integer, seconds_ago: integer }?
local function describeLastSeen(lastSeen)
	return lastSeen
		and {
			x = math.floor(lastSeen.x),
			z = math.floor(lastSeen.z),
			seconds_ago = math.floor((Spring.GetGameFrame() - lastSeen.frame) / Game.gameSpeed),
		}
end

---@param teamID TeamID
---@param order any
---@param groups McpGroups
---@param isKnownSite table<UnitID, true> unfinished buildings that need no warning
---@param routes McpRoutePlan?
---@return table result
local function giveOrder(teamID, order, groups, isKnownSite, routes)
	if type(order) ~= "table" then
		return { ok = false, error = "An order must be an object" }
	elseif order.queue and order.finish_first then
		return { ok = false, error = "Give queue or finish_first, not both" }
	elseif order.flee ~= nil and (order.command ~= "reclaim" or type(order.flee) ~= "boolean") then
		return { ok = false, error = "flee is true or false, and only for reclaim" }
	end
	local mannersErr = checkManners(order)
	if mannersErr then
		return { ok = false, error = mannersErr }
	end
	local unitIDs, skipped, retreating
	if order.group ~= nil then
		if order.unit_ids ~= nil then
			return { ok = false, error = "Give group or unit_ids, not both" }
		end
		unitIDs, retreating = groups:getOrderable(order.group, order.commit)
		if not unitIDs then
			return { ok = false, error = retreating }
		end
	else
		unitIDs, skipped = readUnits(teamID, order)
		if not unitIDs then
			return { ok = false, error = skipped }
		end
	end
	local unitCount, err, details = giveToUnits(teamID, order, unitIDs, groups)
	local interrupted, abandoned, keptBack, route, evading
	if unitCount and not (COMMANDS[order.command] or {}).isState then
		unitIDs = without(unitIDs, details and details.cannot_reach) -- these go on with what they had
		if not order.queue and not order.finish_first then
			for _, siteID in ipairs(details and details.resumed or {}) do
				isKnownSite[siteID] = true
			end
			-- the units still have their old orders, because the new ones are on their way to the simulation
			abandoned = Unfinished.FindAbandoned(teamID, unitIDs, isKnownSite)
		end
		local places = details and details.places
		if details and details.lastSeen then
			places = { { details.lastSeen.x, details.lastSeen.z } }
		end
		route = routes and followRoute(teamID, order, places, unitIDs, routes, groups)
		if not order.queue then
			Flight.Forget(unitIDs)
		end
		if order.flee then
			Flight.Watch(teamID, unitIDs)
		end
		keptBack = findKeptBack(order, places, unitIDs, groups)
		groups:onOrder(unitIDs, details and details.given or { isQueued = order.queue == true })
		evading = groups:getEvading(unitIDs)
		interrupted = groups:onDirectOrder(unitIDs, false)
		interrupted = interrupted[1] and interrupted or nil
	end
	local isEndless = ENDLESS[order.command]
	return {
		ok = unitCount ~= nil,
		units = unitCount,
		error = err,
		returns_to = not isEndless and interrupted or nil,
		taken_from = isEndless and interrupted or nil,
		abandoned = abandoned,
		kept_back = keptBack,
		evading = evading,
		route = route,
		launch = details and details.launch,
		last_seen = details and describeLastSeen(details.lastSeen),
		places = details and details.places,
		resumed = details and details.resumed,
		cannot_reach = details and details.cannot_reach,
		skipped = skipped and skipped[1] and skipped or nil,
		retreating = retreating and retreating > 0 and retreating or nil,
	}
end

---@param orders any[]
---@return table<UnitID, true> isCared the targets that the call itself has units finish, or remove on purpose
local function getCaredFor(orders)
	local isCared = {}
	for _, order in ipairs(orders) do
		if type(order) == "table" and (order.command == "repair" or order.command == "reclaim") and order.target_id then
			isCared[order.target_id] = true
		end
	end
	return isCared
end

local Orders = {}

---@param teamID TeamID
---@param params table
---@param groups McpGroups
---@param enemies McpEnemyGroups? to have the result warn of dangerous ways. Scripts go without, as they order too often
---@return table? result
---@return string? err
function Orders.give_orders(teamID, params, groups, enemies)
	local orders = params.orders
	if type(orders) ~= "table" or #orders == 0 or #orders > MAX_ORDERS then
		return nil, "orders must be a list of 1 to " .. MAX_ORDERS .. " orders"
	end
	if Spring.GetGameFrame() <= 0 then
		return nil, "The game has not started"
	end
	local results, isKnownSite = {}, getCaredFor(orders)
	local routes = enemies and Routes.NewPlan(enemies)
	for i = 1, #orders do
		results[i] = giveOrder(teamID, orders[i], groups, isKnownSite, routes)
	end
	return { results = results }
end

return Orders
