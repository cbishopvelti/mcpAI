local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "MCP Bridge",
		desc = "Shows MCP clients the game as their team sees it, and gives their orders",
		author = "Chris",
		date = "December 2026",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

local IdleUnits = require("modules/mcp_bridge/idle_units")
local KeptState = require("modules/mcp_bridge/kept_state")
local Missiles = require("modules/mcp_bridge/missiles")
local OrderMessage = require("modules/mcp_bridge/order_message")
local Pace = require("modules/mcp_bridge/pace")
local Teams = require("modules/mcp_bridge/teams")
local Turrets = require("modules/mcp_bridge/turrets")
local Unfinished = require("modules/mcp_bridge/unfinished")
local Waiting = require("modules/mcp_bridge/waiting")
local isStateCommand = require("common/stateCommandIDs")

if gadgetHandler:IsSyncedCode() then
	---Has the units finish the buildings they are at, and then carry out the order. The rest of their queue goes.
	---@param unitIDs UnitID[]
	---@param order McpOrder
	---@return UnitID[] others that are at no building
	local function finishFirst(unitIDs, order)
		local others = {}
		for _, unitID in ipairs(unitIDs) do
			local siteID = Unfinished.GetSite(unitID)
			-- queueing the same repair again would cancel it
			if siteID and not (order.commandID == CMD.REPAIR and order.params[1] == siteID) then
				Spring.GiveOrderToUnit(unitID, CMD.REPAIR, { siteID }, {})
				Spring.GiveOrderToUnit(unitID, order.commandID, order.params, { "shift" })
			else
				others[#others + 1] = unitID
			end
		end
		return others
	end

	local receiveKept = KeptState.NewReceiver()
	local speedLimits = Pace.NewLimits()

	function gadget:GameFrame(frame)
		speedLimits:apply(frame)
	end

	function gadget:RecvLuaMsg(message, playerID)
		local isKept = receiveKept(message, function(teamID)
			return Teams.MayPlay(playerID, teamID)
		end)
		if isKept then
			return true
		end
		local order = OrderMessage.Decode(message)
		if not order then
			return false
		end
		if Teams.MayPlay(playerID, order.teamID) then
			local wait
			if order.commandID == CMD.WAIT then
				wait, order.params = order.params[1] == 1, {}
			end
			local unitIDs = {}
			local isStockpile = order.commandID == CMD.STOCKPILE
			local isPace = order.commandID == Pace.COMMAND
			for _, unitID in ipairs(order.unitIDs) do
				if isStockpile then
					if Spring.GetUnitTeam(unitID) == order.teamID and order.params[1] then
						GG.McpSetStockpileTarget(unitID, order.params[1])
					end
				elseif
					Spring.GetUnitTeam(unitID) == order.teamID and (wait == nil or Waiting.IsWaiting(unitID) ~= wait)
				then
					unitIDs[#unitIDs + 1] = unitID
				end
			end
			if isPace then
				speedLimits:set(unitIDs, order.params[1] or 0, (Spring.GetGameFrame()))
				return true
			end
			if table.contains(order.options, "finish") then
				order.options = {}
				unitIDs = finishFirst(unitIDs, order)
			elseif table.contains(order.options, "shift") then
				for _, unitID in ipairs(unitIDs) do
					Turrets.MakeRoom(unitID)
					IdleUnits.MakeRoom(unitID)
				end
			end
			if unitIDs[1] then
				Spring.GiveOrderToUnitArray(unitIDs, order.commandID, order.params, order.options)
			end
		end
		return true
	end

	local isTracked = {} ---@type table<WeaponDefID, boolean>
	for unitDefID in pairs(UnitDefs) do
		local missile = Missiles.Get(unitDefID)
		if missile and missile.launchWith then
			isTracked[missile.weaponDefID] = true
		end
	end

	function gadget:Initialize()
		for weaponDefID in pairs(isTracked) do
			gadgetHandler:RegisterProjectile(weaponDefID)
		end
	end

	local isFlying = {} ---@type table<ProjectileID, true>

	function gadget:ProjectileCreated(projectileID, ownerID, weaponDefID)
		local ownerDefID = isTracked[weaponDefID] and ownerID and Spring.GetUnitDefID(ownerID)
		if ownerDefID then
			isFlying[projectileID] = true
			local x, z
			local targetType, target = Spring.GetProjectileTarget(projectileID)
			if type(target) == "table" then
				x, z = target[1], target[3]
			elseif targetType == string.byte("u") then
				x, _, z = Spring.GetUnitPosition(target)
			end
			SendToUnsynced("mcpMissileLaunched", projectileID, ownerID, ownerDefID, Spring.GetUnitTeam(ownerID), x, z)
		end
	end

	-- Zero-K tells gadgets only the first argument
	function gadget:ProjectileDestroyed(projectileID)
		if isFlying[projectileID] then
			isFlying[projectileID] = nil
			SendToUnsynced("mcpMissileEnded", projectileID, Spring.GetProjectilePosition(projectileID))
		end
	end
	return
end

local ActionCount = require("modules/mcp_bridge/action_count")
local CombatMicro = require("modules/mcp_bridge/combat_micro")
local CommanderWatch = require("modules/mcp_bridge/commander_watch")
local Demand = require("modules/mcp_bridge/demand")
local EnemyGroups = require("modules/mcp_bridge/enemy_groups")
local EnemyMemory = require("modules/mcp_bridge/enemy_memory")
local FactoryExits = require("modules/mcp_bridge/factory_exits")
local FirstProduction = require("modules/mcp_bridge/first_production")
local Flight = require("modules/mcp_bridge/flight")
local Flights = require("modules/mcp_bridge/missile_flights")
local GameFacts = require("modules/mcp_bridge/game_facts")
local Groups = require("modules/mcp_bridge/groups")
local LossWatch = require("modules/mcp_bridge/loss_watch")
local LostExtractors = require("modules/mcp_bridge/lost_extractors")
local MetalPile = require("modules/mcp_bridge/metal_pile")
local Opening = require("modules/mcp_bridge/opening")
local Orders = require("modules/mcp_bridge/orders")
local PlannedOpening = require("modules/mcp_bridge/planned_opening")
local Queries = require("modules/mcp_bridge/queries")
local Scripts = require("modules/mcp_bridge/scripts/runner")
local SightMap = require("modules/mcp_bridge/sight_map")
local Snapshot = require("modules/mcp_bridge/snapshot")
local Strength = require("modules/mcp_bridge/strength")
local UnitKinds = require("modules/mcp_bridge/unit_kinds")
local UnseenAttackers = require("modules/mcp_bridge/unseen_attackers")
local Updates = require("modules/mcp_bridge/updates")

local GAME_SPEED = Game.gameSpeed
local GAIA_TEAM_ID = Spring.GetGaiaTeamID()
local UNKNOWN_UNIT = "unknown" -- for one on radar, as in queries.lua
local RESOURCES = { "metal", "energy" }

-- An enemy that comes back into sight sooner than this is not news.
local RESPOTTED_AFTER = 180 * GAME_SPEED

-- Ways in which the team's own units go that are no loss: it reclaimed or cancelled them, left them unfinished, or built
-- a better one in their place, for which Lua code removes the old one.
local PLANNED_DEATHS = {}
for _, name in ipairs({ "Reclaimed", "ConstructionDecay", "FactoryCancel", "KilledByLua" }) do
	PLANNED_DEATHS[Game.envDamageTypes[name]] = true
end

local SCRIPT_MILLISECONDS = 2 -- for the scripts of all teams, in one frame
local MAY_WRITE_SETTING = "MCPNewScripts" -- 0 keeps clients from writing scripts

local FRONT_FRAMES = 10 -- between two looks at whether an army should withdraw
local KEEP_FRAMES = 10 * GAME_SPEED -- between two copies for a saved game
local KEPT_VERSION = 3 -- to be raised when the tables of groups, standing orders or memories change
-- These change what a saved game keeps, and are worth a copy at once.
local KEPT_METHODS = { set_group = true, run_script = true, stop_script = true, set_updates = true }

-- A client that gets its team this soon after the start hears of the start as if it had been there. The widget has the same.
local START_FRAMES = 60 * GAME_SPEED

local MINOR_KINDS = { economy = true, building = true }

-- In force only while a client has a team, because most games have none.
local EVENT_CALLINS = {
	"GameFrame",
	"GameOver",
	"TeamDied",
	"UnitFinished",
	"UnitFromFactory",
	"UnitCommand",
	"UnitDestroyed",
	"UnitDamaged",
	"UnitEnteredLos",
	"StockpileChanged",
}

---@class McpTeamView
---@field seat McpSeat
---@field allyTeamID AllyteamID
---@field access table what CallAsTeam grants
---@field updates McpUpdates
---@field factoryExits McpFactoryExits
---@field enemyGroups McpEnemyGroups
---@field commanderWatch McpCommanderWatch
---@field lossWatch McpLossWatch
---@field turretOrders table<UnitID, integer> frame at which each construction turret was last told to look for work
---@field idleUnits McpIdleUnits
---@field combatMicro McpCombatMicro
---@field pace McpPace
---@field sightMap McpSightMap
---@field groups McpGroups
---@field lostExtractors McpLostExtractors
---@field metalPile McpMetalPile
---@field scripts McpScripts
---@field awaitsStart boolean
---@field plan McpPlannedStep[]? the opening that the game has yet to give
---@field planned table? what came of it, for the client
---@field wasIdle table<UnitID, boolean>
---@field isNewFactory table<UnitID, true> finished with nothing to make, and not reported yet
---@field lastSpotted table<UnitID, integer> frame at which an enemy last came into sight
---@field isGameOverSent boolean
---@field lastError string? logged already
---@field kept table<McpKeptPart, string> what a saved game has of it
---@field mustKeep boolean whether a client's call changed that

local views = {} ---@type table<TeamID, McpTeamView>
local isRecording = false
local flights = Flights.new()
-- LuaUI and its seats come back after a reload, and nobody would tell the clients that their groups and scripts are gone.
local widgetRunID ---@type string?
local viewsBeforeReload = {} ---@type table<TeamID, McpTeamView>

---@class McpLoad that the match comes from a saved game
---@field id string another each time, also for the same saved game
---@field time integer game seconds

local loaded ---@type McpLoad?
local hasStarted = false
local isKeptUnread = {} ---@type table<TeamID, true> teams whose client has yet to get back what the saved game kept

local workerDefIDs = {} ---@type UnitDefID[] builders and factories
for unitDefID in pairs(UnitDefs) do
	if UnitKinds.NeedsOrders(unitDefID) then
		workerDefIDs[#workerDefIDs + 1] = unitDefID
	end
end

local function isIdle(unitID)
	local unitDefID = Spring.GetUnitDefID(unitID)
	return unitDefID ~= nil and not Spring.GetUnitIsDead(unitID) and IdleUnits.IsFree(unitID, unitDefID)
end

---@param teamID TeamID
---@param groups McpGroups
---@param enemyGroups McpEnemyGroups
---@param lostExtractors McpLostExtractors
---@return table
local function getSummary(teamID, groups, enemyGroups, lostExtractors)
	local summary = Queries.get_summary(teamID, {}) --[[@as table]]
	summary.idle_builders = table.filterArray(summary.idle_builders, function(unitID)
		return not groups:isStandingBy(unitID)
	end)
	summary.enemy_groups = enemyGroups:describe()
	summary.remembered_armies = enemyGroups:describeRemembered()
	summary.lost_extractors = lostExtractors:describe()
	return summary
end

---@param teamID TeamID
---@return boolean
local function isEnemyOf(teamID, otherTeamID)
	return otherTeamID ~= GAIA_TEAM_ID and not Spring.AreTeamsAllied(otherTeamID, teamID)
end

---To be called as the team.
---@param teamID TeamID
local function rememberVisible(teamID)
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		local unitTeamID = Spring.GetUnitTeam(unitID)
		if unitTeamID and isEnemyOf(teamID, unitTeamID) then
			EnemyMemory.See(teamID, unitID)
		end
	end
end

local library = { ---@type McpScriptsLibrary
	get = function(name)
		return Script.LuaUI.McpGetScript(name)
	end,
	checkSave = function(name, code)
		return Script.LuaUI.McpCheckScript(name, code)
	end,
	save = function(name, description, code)
		return Script.LuaUI.McpSaveScript(name, description, code)
	end,
	addRecords = function(changes)
		if Script.LuaUI("McpRecordScripts") then
			Script.LuaUI.McpRecordScripts(changes)
		end
	end,
}

---@param seat McpSeat
---@return McpTeamView
local function newView(seat)
	local teamID = seat.teamID
	local updates ---@type McpUpdates
	local view ---@type McpTeamView
	local earlier = viewsBeforeReload[teamID] or {}
	viewsBeforeReload[teamID] = nil
	local kept = isKeptUnread[teamID] and Snapshot.Decode(KeptState.Get(teamID, "state")) or nil
	isKeptUnread[teamID] = nil
	if kept and kept.version ~= KEPT_VERSION then
		kept = nil
	end
	local groups = earlier.groups or Groups.new(teamID)
	local enemyGroups = earlier.enemyGroups or EnemyGroups.new(teamID)
	local lostExtractors = earlier.lostExtractors or LostExtractors.new(teamID, kept and kept.lostExtractors)
	local function record(event)
		local frame = Spring.GetGameFrame() -- it returns a second value, which `record` must not get
		updates:record(event, frame)
	end
	if kept then
		groups:import(kept.groups)
		Flight.Import(kept.fleers)
		EnemyMemory.Import(teamID, kept.memories)
		enemyGroups:import(kept.armies)
	end
	if not earlier.groups then
		FirstProduction.Import(teamID, kept and kept.productions)
	end
	local scripts = earlier.scripts or Scripts.new(teamID, groups, library)
	local combatMicro = CombatMicro.new(teamID, record)
	groups:connect({
		isIdle = function(unitID)
			return isIdle(unitID) and not combatMicro:isAway(unitID)
		end,
		record = record,
		enemies = enemyGroups,
		findFront = function(unitIDs)
			return Strength.FindFront(teamID, unitIDs, enemyGroups)
		end,
		assess = function(unitIDs, x, z, areAllThere)
			return Strength.Assess(teamID, unitIDs, x, z, enemyGroups, areAllThere)
		end,
		onReturned = function(group, unitIDs)
			scripts:onReturned(group, unitIDs)
		end,
	})
	scripts:connect(record)
	updates = Updates.new({
		getSummary = function()
			return getSummary(teamID, groups, enemyGroups, lostExtractors)
		end,
		isIdle = function(unitID)
			return isIdle(unitID) and not groups:isStandingBy(unitID)
		end,
		getOpening = function()
			local opening = Opening.Describe(teamID, Queries)
			if opening then
				opening.planned = view.planned
			end
			return opening
		end,
		assessFight = function(x, z)
			return Strength.Assess(teamID, Strength.GetArmy(teamID), x, z, enemyGroups)
		end,
		send = function(message)
			Script.LuaUI.McpDeliver(seat.clientID, message, seat.seatID)
		end,
	})
	local frame = Spring.GetGameFrame()
	updates:restart(frame)
	if not earlier.updates and frame > 0 then
		if not kept and frame < START_FRAMES then
			record({ event = "game_start" })
		else
			updates:hurry() -- the client has heard nothing yet, so its first news need not wait
		end
	end
	if earlier.updates then
		updates:configure(earlier.updates:getSettings())
	end
	if kept then
		updates:configure(kept.settings)
		scripts:import(kept.scripts, Snapshot.Decode(KeptState.Get(teamID, "codes")) or {})
	end
	local access = { ctrl = teamID, read = teamID, select = teamID }
	CallAsTeam(access, rememberVisible, teamID)
	view = {
		seat = seat,
		allyTeamID = Spring.GetTeamAllyTeamID(teamID),
		access = access,
		updates = updates,
		factoryExits = FactoryExits.new(),
		enemyGroups = enemyGroups,
		commanderWatch = CommanderWatch.new(teamID),
		lossWatch = LossWatch.new(teamID),
		turretOrders = {},
		idleUnits = IdleUnits.new(teamID),
		combatMicro = combatMicro,
		pace = Pace.new(teamID),
		sightMap = earlier.sightMap or SightMap.new(),
		groups = groups,
		lostExtractors = lostExtractors,
		metalPile = MetalPile.new(),
		scripts = scripts,
		awaitsStart = frame <= 0,
		wasIdle = {},
		isNewFactory = {},
		lastSpotted = {},
		isGameOverSent = false,
		kept = {},
		mustKeep = true,
	}
	return view
end

---Has the next saved game hold the client's groups, scripts and settings as they are now.
---@param view McpTeamView
local function keep(view)
	view.mustKeep = false
	local teamID = view.seat.teamID
	local scripts, codes = view.scripts:export()
	local parts = {
		codes = Snapshot.Encode(codes),
		state = Snapshot.Encode({
			version = KEPT_VERSION,
			groups = view.groups:export(),
			fleers = Flight.Export(teamID),
			productions = FirstProduction.Export(teamID),
			memories = EnemyMemory.Export(teamID),
			armies = view.enemyGroups:export(),
			lostExtractors = view.lostExtractors:export(),
			settings = view.updates:getSettings(),
			scripts = scripts,
		}),
	}
	for _, part in ipairs({ "codes", "state" }) do -- a script needs its code
		if view.kept[part] ~= parts[part] then
			view.kept[part] = parts[part]
			KeptState.Send(teamID, part, parts[part])
		end
	end
end

---@param teamID TeamID
local function keepNothing(teamID)
	KeptState.Send(teamID, "state", "")
	KeptState.Send(teamID, "codes", "")
end

---@param seats McpSeat[]
local function followSeats(seats)
	local current = {}
	for _, seat in ipairs(seats) do
		local view = views[seat.teamID]
		if view and view.seat.seatID == seat.seatID then
			current[seat.teamID] = view
		elseif Teams.MayPlay(Spring.GetLocalPlayerID(), seat.teamID) then
			current[seat.teamID] = newView(seat)
		end
	end
	for teamID in pairs(views) do
		if not current[teamID] then
			keepNothing(teamID) -- the groups of a client that left go with it
		end
	end
	views = current

	local shouldRecord = next(views) ~= nil
	if shouldRecord ~= isRecording then
		isRecording = shouldRecord
		for _, name in ipairs(EVENT_CALLINS) do
			if shouldRecord then
				gadgetHandler:UpdateCallIn(name)
			else
				gadgetHandler:RemoveCallIn(name)
			end
		end
	end
end

local methods = {} ---@type table<string, fun(teamID: TeamID, params: table): table?, string?>
for _, source in ipairs({ Queries, Orders }) do
	for name, method in pairs(source) do
		methods[name] = method
	end
end

function methods.get_summary(teamID)
	local view = views[teamID]
	local summary = getSummary(teamID, view.groups, view.enemyGroups, view.lostExtractors)
	summary.demand = Demand.Describe(teamID) -- not in updates, which would grow by it each time
	return summary
end

function methods.get_path(teamID, params)
	return Queries.get_path(teamID, params, views[teamID].enemyGroups)
end

function methods.compare_strength(teamID, params)
	local view = views[teamID]
	return Strength.Compare(teamID, params, view.groups, view.enemyGroups, view.sightMap)
end

---Gives orders that are the client's own, which count as its actions.
---@param teamID TeamID
---@param params table
---@return table? result
---@return string? err
local function giveClientOrders(teamID, params)
	local result, err = Orders.give_orders(teamID, params, views[teamID].groups, views[teamID].enemyGroups)
	local count = 0
	for _, order in ipairs(result and result.results or {}) do
		count = count + (order.ok and 1 or 0)
	end
	if count > 0 then
		ActionCount.Send(teamID, count)
	end
	return result, err
end

function methods.give_orders(teamID, params)
	return giveClientOrders(teamID, params)
end

function methods.set_group(teamID, params)
	return views[teamID].groups:set(params)
end

function methods.list_groups(teamID, params)
	return views[teamID].groups:list(params)
end

---@return boolean
local function mayWriteScripts()
	return Spring.GetConfigInt(MAY_WRITE_SETTING, 1) ~= 0
end

function methods.run_script(teamID, params)
	if params.code ~= nil and not mayWriteScripts() then
		return nil,
			"The player does not let you write scripts. You can run those that list_scripts shows, by name alone"
	end
	return views[teamID].scripts:run(params)
end

function methods.stop_script(teamID, params)
	return views[teamID].scripts:stop(params)
end

function methods.list_scripts(teamID, params)
	if params.name ~= nil then
		local script = type(params.name) == "string" and library.get(params.name)
		if not script or not script.isEnabled then
			return nil, "The library has no script " .. tostring(params.name) .. " for you"
		end
		return { name = script.name, description = script.description, code = script.code }
	end
	return {
		running = views[teamID].scripts:list(),
		library = Script.LuaUI.McpListScripts(),
		may_write = mayWriteScripts(),
	}
end

function methods.plan_opening(teamID, params)
	local err = PlannedOpening.Check(params.steps)
	if err then
		return nil, err
	elseif Spring.GetGameFrame() >= START_FRAMES then
		return nil, "The match is under way. Use give_orders"
	end
	views[teamID].plan = params.steps
	return { steps = #params.steps }
end

function methods.set_updates(teamID, params)
	local updates = views[teamID].updates
	local frame = Spring.GetGameFrame()
	local microErr = params.micro_seconds ~= nil and updates:setMicro(params.micro_seconds, frame)
	if microErr then
		return nil, microErr
	end
	return updates:configure(params)
end

---@class McpRequest
---@field clientID integer
---@field teamID TeamID
---@field id integer
---@field method string
---@field params table

---@param request McpRequest
local function answer(request)
	local response = { type = "response", id = request.id, ok = false }
	local view, method = views[request.teamID], methods[request.method]
	if not view then
		response.error = "You may not play this team"
	elseif not method then
		response.error = "Unknown method: " .. request.method
	else
		local ran, result, err = pcall(CallAsTeam, view.access, method, request.teamID, request.params)
		if not ran then
			Spring.Log(gadget:GetInfo().name, LOG.ERROR, request.method .. ": " .. tostring(result))
			response.error = "The game failed to run " .. request.method .. "; see its infolog.txt"
		elseif result == nil then
			response.error = err or "No result"
		else
			response.ok = true
			response.result = result
			view.mustKeep = view.mustKeep or KEPT_METHODS[request.method] or false
		end
	end
	Script.LuaUI.McpDeliver(request.clientID, response)
end

---To be called as the view's team, so that an enemy looks as it does to that team.
---@param view McpTeamView
---@param name string
---@param unitID UnitID
---@param attacker table? what the event says of who did it
---@param metal number? what was lost with it
local function recordUnit(view, name, unitID, attacker, metal)
	local unitDefID = Spring.GetUnitDefID(unitID)
	local x, _, z = Spring.GetUnitPosition(unitID)
	if unitDefID and x then
		local event = {
			event = name,
			unit_id = unitID,
			name = UnitDefs[unitDefID].name,
			x = math.floor(x),
			z = math.floor(z),
			attacker = attacker,
		}
		view.scripts:onEvent(event)
		view.updates:record(
			event,
			Spring.GetGameFrame(),
			name == "under_attack" and MINOR_KINDS[UnitKinds.GetKind(unitDefID)],
			metal
		)
	end
end

local function recordUnitAs(view, name, unitID, metal)
	CallAsTeam(view.access, recordUnit, view, name, unitID, nil, metal)
end

---What the team knows of an enemy that hits it: it sees the enemy, has it on radar, or remembers the building. Of any other,
---it can tell where the shots come from.
---@param view McpTeamView
---@param unitID UnitID
---@param attackerID UnitID
---@param sector integer?
---@param weaponDefID WeaponDefID?
---@return table attacker without a `unit_id` for one that the team does not know
local function describeAttacker(view, unitID, attackerID, sector, weaponDefID)
	local unitDefID = Spring.GetUnitDefID(attackerID)
	local x, _, z = Spring.GetUnitPosition(attackerID)
	if not unitDefID or not x then
		local memory = EnemyMemory.Get(view.seat.teamID, attackerID)
		if memory then
			unitDefID, x, z = memory.defID, memory.x, memory.z
		elseif not x then
			return sector and UnseenAttackers.Describe(unitID, sector, view.allyTeamID, weaponDefID) or {}
		end
	end
	local attackerName = unitDefID and UnitDefs[unitDefID].name or UNKNOWN_UNIT
	return { unit_id = attackerID, name = attackerName, x = math.floor(x), z = math.floor(z) }
end

---@param view McpTeamView
---@param name string
---@param unitID UnitID
---@param attackerID UnitID?
---@param sector integer? where from, for an attacker that the team does not know
---@param weaponDefID WeaponDefID?
---@param metal number?
local function recordHit(view, name, unitID, attackerID, sector, weaponDefID, metal)
	local attacker = attackerID and describeAttacker(view, unitID, attackerID, sector, weaponDefID)
	recordUnit(view, name, unitID, attacker, metal)
end

-- The engine leaves out many idle units, such as finished factories and new builders.
---@param view McpTeamView
local function recordNewlyIdle(view)
	local idle = {}
	for _, unitID in ipairs(Spring.GetTeamUnitsByDefs(view.seat.teamID, workerDefIDs)) do
		if isIdle(unitID) and not view.groups:isStandingBy(unitID) then
			idle[unitID] = true
			if not view.wasIdle[unitID] then
				recordUnit(view, "unit_idle", unitID)
				if view.isNewFactory[unitID] then
					view.updates:hurry()
				end
			end
			view.isNewFactory[unitID] = nil
		end
	end
	view.wasIdle = idle
end

---@param view McpTeamView
---@param frame integer
local function recordBlockedFactories(view, frame)
	for _, blocked in ipairs(view.factoryExits:check(view.seat.teamID, frame)) do
		local x, _, z = Spring.GetUnitPosition(blocked.factoryID)
		view.updates:record({
			event = "factory_blocked",
			unit_id = blocked.factoryID,
			name = UnitDefs[Spring.GetUnitDefID(blocked.factoryID)].name,
			x = math.floor(x),
			z = math.floor(z),
			blocked_by = {
				unit_id = blocked.blockerID,
				name = UnitDefs[Spring.GetUnitDefID(blocked.blockerID)].name,
			},
		}, frame)
	end
end

---@param view McpTeamView
---@param frame integer
local function recordThreats(view, frame)
	for _, event in ipairs(view.commanderWatch:check(view.enemyGroups:getVisible(), frame)) do
		view.scripts:onEvent(event)
		view.updates:record(event, frame)
	end
end

---@param view McpTeamView
---@param frame integer
local function recordLosses(view, frame)
	local function getGroup(unitID)
		return view.groups:getName(unitID)
	end
	local function assess(unitIDs, x, z)
		return Strength.Assess(view.seat.teamID, unitIDs, x, z, view.enemyGroups)
	end
	for _, event in ipairs(view.lossWatch:check(getGroup, assess, frame)) do
		view.updates:record(event, frame)
	end
end

---Whether the units are the player's to command, so that they do nothing by themselves.
---@param view McpTeamView
---@return boolean
local function isPlayersOwn(view)
	local _, _, isSpectator, playerTeamID = Spring.GetPlayerInfo(Spring.GetLocalPlayerID(), false)
	return not isSpectator and playerTeamID == view.seat.teamID
end

---@param view McpTeamView
---@param frame integer
local function steerFights(view, frame)
	view.combatMicro:steer(function(unitID)
		return view.groups:getScriptGroup(unitID) ~= nil
	end, function(unitID)
		return view.groups:standsFast(unitID)
	end, frame)
end

---@param view McpTeamView
---@param frame integer
local function employIdle(view, frame)
	-- the game's own widget looks after the player's turrets
	if isPlayersOwn(view) then
		return
	end
	Turrets.Employ(view.seat.teamID, view.turretOrders, frame)
	local function isStandingBy(unitID)
		return view.groups:isStandingBy(unitID) or view.combatMicro:isAway(unitID)
	end
	local function mayGo(unitID, x, z)
		return view.groups:mayGo(unitID, x, z)
	end
	view.idleUnits:employBuilders(isStandingBy, mayGo, frame)
	view.idleUnits:employArmed(isStandingBy, mayGo, frame, function(unitID)
		recordUnit(view, "army_idle", unitID)
	end)
end

---@param view McpTeamView
---@param frame integer
local function steerBuilders(view, frame)
	Flight.Tick(view.seat.teamID, view.enemyGroups:getVisible(), function(unitID, x, z)
		return view.groups:mayGo(unitID, x, z)
	end, frame)
end

---Tells of metal that nothing uses. A person who plays the team sees that for themselves.
---@param view McpTeamView
---@param frame integer
local function recordMetalPile(view, frame)
	local teamID = view.seat.teamID
	local metal, storage, _, income = GameFacts.GetResource(teamID, "metal")
	if metal and not isPlayersOwn(view) and view.metalPile:check(metal, storage, income, frame) then
		local energy, energyStorage = GameFacts.GetResource(teamID, "energy")
		view.updates:record({
			event = "metal_piling_up",
			metal = math.floor(metal),
			lacks = MetalPile.GetLack(energy, energyStorage, Queries.get_summary(teamID, {}).idle_factories),
		}, frame)
	end
end

---@param view McpTeamView
---@param frame integer
local function recordNews(view, frame)
	for _, resource in ipairs(RESOURCES) do
		local current, storage = GameFacts.GetResource(view.seat.teamID, resource)
		if current and storage then
			view.updates:checkResource(resource, current, storage, frame, function()
				return Demand.GetNames(view.seat.teamID, resource)
			end)
		end
	end
	recordMetalPile(view, frame)
	view.groups:tick()
	view.pace:keep(view.groups:getMarches(), view.enemyGroups:getVisible(), frame)
	recordNewlyIdle(view)
	recordBlockedFactories(view, frame)
end

---Runs a step as the view's team. An error in it must not keep updates from this team or from the others.
---@param view McpTeamView
---@param step fun(...: any)
---@return boolean ran
local function try(view, step, ...)
	local ran, err = pcall(CallAsTeam, view.access, step, ...)
	if not ran and view.lastError ~= err then
		view.lastError = err
		Spring.Log(gadget:GetInfo().name, LOG.ERROR, "Team " .. view.seat.teamID .. ": " .. tostring(err))
	end
	return ran
end

---@param view McpTeamView
---@param frame integer
local function follow(view, frame)
	try(view, view.enemyGroups.look, view.enemyGroups, frame)
	try(view, view.sightMap.look, view.sightMap, frame)
	try(view, recordNews, view, frame)
	try(view, recordThreats, view, frame)
	try(view, recordLosses, view, frame)
	try(view, steerBuilders, view, frame)
	try(view, employIdle, view, frame)
	if not try(view, view.updates.tick, view.updates, frame) then
		view.updates:clear() -- an event that cannot be sent would stop all later ones
	end
end

---@param view McpTeamView
---@param frame integer
local function watchFronts(view, frame)
	if view.groups:hasFronts() then
		view.enemyGroups:look(frame)
		view.groups:watchFronts()
	end
end

---@param view McpTeamView
---@param won boolean
local function sendGameOver(view, won)
	if not view.isGameOverSent then
		view.isGameOverSent = true
		local frame = Spring.GetGameFrame()
		view.updates:record({ event = "game_over", won = won }, frame)
		CallAsTeam(view.access, view.updates.send, view.updates, "event", frame)
		view.scripts:onGameOver(won)
	end
end

local function isEnemy(view, teamID)
	return isEnemyOf(view.seat.teamID, teamID)
end

---@param view McpTeamView
---@param name string
---@param unitID UnitID
---@param attackerID UnitID?
---@param attackerTeam TeamID?
---@param weaponDefID WeaponDefID?
---@param metal number? what was lost with the unit
local function recordHitAs(view, name, unitID, attackerID, attackerTeam, weaponDefID, metal)
	local isByEnemy = attackerID and attackerTeam and isEnemy(view, attackerTeam)
	if isByEnemy then
		local sector = UnseenAttackers.GetSector(unitID, attackerID --[[@as UnitID]])
		CallAsTeam(view.access, recordHit, view, name, unitID, attackerID, sector, weaponDefID, metal)
	else
		CallAsTeam(view.access, recordHit, view, name, unitID, nil, nil, nil, metal)
	end
end

---@param view McpTeamView
---@param unitID UnitID
---@param name string
---@param fields table what the event has besides the unit
local function recordMissile(view, event, unitID, name, fields)
	fields.event, fields.unit_id, fields.name = event, unitID, name
	view.updates:record(fields, Spring.GetGameFrame(), false)
end

local function onMissileLaunched(_, projectileID, ownerID, ownerDefID, teamID, targetX, targetZ)
	local flight = flights:start(projectileID, ownerID, ownerDefID, teamID, targetX, targetZ)
	local frame = Spring.GetGameFrame()
	for viewTeamID, view in pairs(views) do
		if viewTeamID == teamID then
			recordMissile(view, "missile_launched", ownerID, flight.name, {
				target_x = flight.targetX,
				target_z = flight.targetZ,
				ready = Spring.GetUnitStockpile(ownerID) or 0,
			})
		elseif flight.isNuke and isEnemy(view, teamID) then
			-- the game announces a launch to every enemy, but not from where or to where
			view.updates:record({ event = "enemy_nuke_launched" }, frame)
		end
	end
end

local function onMissileEnded(_, projectileID, x, y, z)
	if x then
		flights:finish(projectileID, x, y, z, (Spring.GetGameFrame()))
	end
end

---@param view McpTeamView
---@param flight McpFlight
local function recordFlightEnd(view, flight)
	local ended = flight.ended
	local result = {
		result = ended.isIntercepted and "intercepted" or "landed",
		x = ended.x,
		z = ended.z,
		destroyed = Flights.CountKills(flight, view.allyTeamID),
	}
	if view.seat.teamID == flight.teamID then
		recordMissile(view, "missile_result", flight.ownerID, flight.name, result)
	elseif flight.isNuke and isEnemy(view, flight.teamID) then
		local isSeen = Spring.IsPosInLos(ended.x, ended.y, ended.z, view.allyTeamID)
			or Spring.IsPosInAirLos(ended.x, ended.y, ended.z, view.allyTeamID)
		if isSeen or result.destroyed then
			result.event = "enemy_nuke_result"
			view.updates:record(result, (Spring.GetGameFrame()))
		end
	end
end

function gadget:Initialize()
	gadgetHandler:AddSyncAction("mcpMissileLaunched", onMissileLaunched)
	gadgetHandler:AddSyncAction("mcpMissileEnded", onMissileEnded)
	gadgetHandler:RegisterUnitCommand(CMD.ANY)
	for _, name in ipairs(EVENT_CALLINS) do
		gadgetHandler:RemoveCallIn(name)
	end
end

---A new match has its first update before its first frame.
local function lookForLoad()
	hasStarted = true
	local frame = Spring.GetGameFrame()
	if frame <= 0 then
		return
	end
	-- os.time is too coarse for the engine's numbers
	loaded = { id = os.date("%Y-%m-%d %H:%M:%S"), time = math.floor(frame / GAME_SPEED) }
	for _, teamID in ipairs(Spring.GetTeamList()) do
		if KeptState.Get(teamID, "state") then
			isKeptUnread[teamID] = true
		end
	end
end

---Keeps the views until the clients are back, after a reload of LuaUI.
local function suspend()
	if isRecording then
		for teamID, view in pairs(views) do
			viewsBeforeReload[teamID] = view
		end
		views = {} -- first, so that a saved game keeps them
		followSeats({})
	end
end

function gadget:Update()
	if not hasStarted then
		lookForLoad()
	end
	-- the widget comes and goes; without it nobody has a seat
	if not Script.LuaUI("McpTake") then
		suspend()
		return
	end
	local seats, requests, stops, runID = Script.LuaUI.McpTake(loaded)
	if runID ~= widgetRunID then
		widgetRunID = runID
		suspend()
	end
	followSeats(seats)
	for _, stop in ipairs(stops or {}) do
		if views[stop.teamID] then
			views[stop.teamID].scripts:onStoppedByPlayer(stop.group)
		end
	end
	for _, request in ipairs(requests) do
		answer(request)
	end
	for _, view in pairs(views) do
		if view.mustKeep then
			keep(view)
		end
	end
end

---For the player's screen.
local function showRunningScripts()
	local running = {}
	for teamID, view in pairs(views) do
		for _, script in ipairs(view.scripts:list()) do
			script.teamID = teamID
			running[#running + 1] = script
		end
	end
	table.sort(running, function(a, b)
		return a.teamID < b.teamID or a.teamID == b.teamID and a.group < b.group
	end)
	if Script.LuaUI("McpShowScripts") then
		Script.LuaUI.McpShowScripts(running)
	end
end

---Gives the opening that the client planned, unless its builder has orders already.
---@param view McpTeamView
---@param frame integer
local function runPlan(view, frame)
	if frame >= START_FRAMES then
		view.plan = nil
		return
	end
	local teamID = view.seat.teamID
	local builderID = Spring.GetTeamUnitsByDefs(teamID, workerDefIDs)[1]
	if not builderID or not Script.LuaUI.McpGetSpots() then
		return -- a moment later
	end
	local steps = view.plan --[[@as McpPlannedStep[] ]]
	view.plan = nil
	if not isIdle(builderID) then
		return
	end
	local orders = PlannedOpening.MakeOrders(steps, builderID, Teams.GetFaction(teamID))
	local results = assert(giveClientOrders(teamID, { orders = orders })).results
	local problems = {}
	for i, result in ipairs(results) do
		if not result.ok then
			problems[#problems + 1] = result.error
		end
	end
	view.planned = { done = #orders - #problems, problems = problems[1] and problems or nil }
end

function gadget:GameFrame(frame)
	local count = table.count(views)
	for _, view in pairs(views) do
		if view.awaitsStart and frame > 0 then
			-- the engine's own GameStart does not come in Zero-K
			view.awaitsStart = false
			view.updates:record({ event = "game_start" }, frame)
		end
		if view.plan and frame > 0 then
			try(view, runPlan, view, frame)
		end
		try(view, view.scripts.tick, view.scripts, frame, SCRIPT_MILLISECONDS / count)
		if not GameFacts.UNITS_STEER_THEMSELVES and not isPlayersOwn(view) then
			try(view, steerFights, view, frame)
		end
	end
	if frame % GAME_SPEED == 0 then
		for _, flight in ipairs(flights:takeEnded(frame)) do
			for _, view in pairs(views) do
				recordFlightEnd(view, flight)
			end
		end
		for _, view in pairs(views) do
			EnemyMemory.Refresh(view.seat.teamID, view.allyTeamID, frame)
			follow(view, frame)
			if frame % KEEP_FRAMES == 0 then
				keep(view)
			end
		end
		showRunningScripts()
	elseif frame % FRONT_FRAMES == 0 then
		for _, view in pairs(views) do
			try(view, watchFronts, view, frame)
		end
	end
end

function gadget:GameOver(winningAllyTeams)
	for _, view in pairs(views) do
		sendGameOver(view, table.contains(winningAllyTeams, view.allyTeamID))
	end
end

function gadget:TeamDied(teamID)
	if views[teamID] then
		sendGameOver(views[teamID], false)
	end
end

---Has a new factory make what the client planned for it.
---@param view McpTeamView
---@param unitID UnitID
---@param unitDefID UnitDefID
local function startFactory(view, unitID, unitDefID)
	local teamID = view.seat.teamID
	local x, _, z = Spring.GetUnitPosition(unitID)
	local produce = FirstProduction.Take(teamID, UnitDefs[unitDefID].name, x, z)
	if not produce then
		view.isNewFactory[unitID] = true
		return
	end
	local orders = {}
	for i, item in ipairs(produce) do
		orders[i] = { unit_ids = { unitID }, command = "produce", name = item.name, count = item.count }
	end
	giveClientOrders(teamID, { orders = orders })
end

function gadget:UnitFinished(unitID, unitDefID, unitTeam)
	local view = views[unitTeam]
	if view then
		recordUnitAs(view, "unit_finished", unitID)
		if UnitDefs[unitDefID].isFactory then
			try(view, startFactory, view, unitID, unitDefID)
		end
	end
end

function gadget:UnitFromFactory(unitID, unitDefID, unitTeam, factoryID)
	if views[unitTeam] then
		views[unitTeam].groups:onProduced(unitID, unitDefID, factoryID)
	end
end

function gadget:UnitCommand(unitID, _, unitTeam, commandID, _, options, _, _, _, isFromLua)
	-- Synced Lua gives the orders of clients and of groups. The engine calls a person's order synced too.
	if views[unitTeam] and not isFromLua and not isStateCommand[commandID] and commandID ~= CMD.WAIT then
		views[unitTeam].groups:onDirectOrder({ unitID }, true)
		if not options.shift then
			Flight.Forget({ unitID })
		end
	end
end

function gadget:StockpileChanged(unitID, unitDefID, unitTeam, _, oldCount, newCount)
	local missile = Missiles.Get(unitDefID)
	if views[unitTeam] and missile and missile.launchWith and newCount > oldCount then
		recordMissile(views[unitTeam], "missile_ready", unitID, UnitDefs[unitDefID].name, { ready = newCount })
	end
end

---@param unitID UnitID
---@param unitDefID UnitDefID
---@param unitTeam TeamID
---@param attackerTeam TeamID
---@param weaponDefID WeaponDefID
local function addMissileKill(unitID, unitDefID, unitTeam, attackerTeam, weaponDefID)
	local x, _, z = Spring.GetUnitPosition(unitID)
	local seenBy = {}
	for _, view in pairs(views) do
		seenBy[view.allyTeamID] = Spring.GetTeamAllyTeamID(unitTeam) == view.allyTeamID
			or Spring.IsUnitInLos(unitID, view.allyTeamID)
	end
	flights:addKill(weaponDefID, attackerTeam, { name = UnitDefs[unitDefID].name, x = x, z = z, seenBy = seenBy })
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, _, attackerTeam, weaponDefID)
	if attackerTeam and weaponDefID and flights:isOf(weaponDefID, attackerTeam) then
		addMissileKill(unitID, unitDefID, unitTeam, attackerTeam, weaponDefID)
	end
	if views[unitTeam] then
		local view = views[unitTeam]
		-- what an enemy destroyed was not removed on purpose, whatever the engine calls it
		local isByEnemy = attackerTeam ~= nil and isEnemy(view, attackerTeam)
		view.scripts:onLoss(unitID, UnitDefs[unitDefID].metalCost or 0)
		CallAsTeam(view.access, view.groups.onDestroyed, view.groups, unitID, not isByEnemy and weaponDefID or nil)
	end
	local isUnfinished, progress = Spring.GetUnitIsBeingBuilt(unitID)
	local metal = (UnitDefs[unitDefID].metalCost or 0) * (isUnfinished and progress or 1)
	for teamID, view in pairs(views) do
		if teamID == unitTeam then
			if not PLANNED_DEATHS[weaponDefID] or (attackerTeam and isEnemy(view, attackerTeam)) then
				view.lossWatch:onDestroyed(unitID)
				recordHitAs(view, "unit_destroyed", unitID, attackerID, attackerTeam, weaponDefID, metal)
				view.lostExtractors:onLoss(unitID, unitDefID)
			end
		elseif isEnemy(view, unitTeam) and Spring.IsUnitInLos(unitID, view.allyTeamID) then
			local isKill = not PLANNED_DEATHS[weaponDefID] or (attackerTeam and not isEnemy(view, attackerTeam))
			recordUnitAs(view, "enemy_destroyed", unitID, isKill and metal or nil)
			if attackerID and attackerTeam == teamID then
				view.scripts:onKill(attackerID, UnitDefs[unitDefID].metalCost or 0)
			end
			EnemyMemory.Forget(teamID, unitID)
			view.enemyGroups:forget(unitID)
		end
		view.lastSpotted[unitID] = nil
		view.isNewFactory[unitID] = nil
		view.turretOrders[unitID] = nil
	end
end

function gadget:UnitDamaged(unitID, unitDefID, unitTeam, damage, isParalyzer, weaponDefID, ...)
	local attackerID, attackerTeam = GameFacts.ReadAttacker(...)
	if not isParalyzer and attackerTeam and attackerTeam ~= unitTeam then
		for _, teamID in ipairs({ unitTeam, attackerTeam }) do
			if views[teamID] then
				views[teamID].combatMicro:onDamaged(unitID, unitDefID, damage, attackerID)
			end
		end
	end
	if views[unitTeam] then
		recordHitAs(views[unitTeam], "under_attack", unitID, attackerID, attackerTeam, weaponDefID)
		if attackerTeam and isEnemy(views[unitTeam], attackerTeam) then
			local view = views[unitTeam]
			CallAsTeam(view.access, view.groups.onHit, view.groups, unitID, attackerID)
			CallAsTeam(view.access, Flight.OnHit, unitID, attackerID)
			CallAsTeam(view.access, view.idleUnits.onHit, view.idleUnits, unitID, attackerID, (Spring.GetGameFrame()))
		end
	end
end

function gadget:UnitEnteredLos(unitID, unitTeam, allyTeamID, unitDefID)
	local frame = Spring.GetGameFrame()
	local isBuilding = UnitDefs[unitDefID].speed == 0
	for _, view in pairs(views) do
		if view.allyTeamID == allyTeamID and isEnemy(view, unitTeam) then
			local lastSpotted = view.lastSpotted[unitID]
			view.lastSpotted[unitID] = frame
			if not lastSpotted or (not isBuilding and frame - lastSpotted >= RESPOTTED_AFTER) then
				recordUnitAs(view, "enemy_spotted", unitID)
			end
			CallAsTeam(view.access, EnemyMemory.See, view.seat.teamID, unitID)
		end
	end
end
