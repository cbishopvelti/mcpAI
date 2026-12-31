-- The scripts that a client runs, each for one of its groups. Runs in the gadget's unsynced half, as the client's team.

local Orders = require("modules/mcp_bridge/orders")
local Queries = require("modules/mcp_bridge/queries")
local Sandbox = require("modules/mcp_bridge/scripts/sandbox")
local Troops = require("modules/mcp_bridge/standing_orders/troops")

local GAME_SPEED = Game.gameSpeed
local MAX_SCRIPTS = 20
-- One script pauses after this many milliseconds, at its next call to the game.
local MAX_SLICE = 1
local MAX_ORDERS_PER_SECOND = 100
-- What a loop tells must not fill the LLM's context.
local MAX_MESSAGES, MESSAGES_FRAMES = 5, 60 * GAME_SPEED
local MAX_MESSAGE_LENGTH = 200
local MAX_NAME_LENGTH = 40
local SAVE_FRAMES = 30 * GAME_SPEED

local QUERIES = {
	"get_summary",
	"get_unit_type",
	"get_path",
	"list_units",
	"list_features",
	"find_build_position",
}
local EVENTS = {
	unit_finished = true,
	unit_destroyed = true,
	under_attack = true,
	commander_threatened = true,
	enemy_spotted = true,
	enemy_destroyed = true,
}

-- Orders that a unit gets again when it comes back. Others may be done by then, or cost a missile.
local MAX_REPEATED = 20
local CAN_REPEAT = { move = true, fight = true, patrol = true, guard = true, attack = true }

---The client's groups as the orders of a script see them: such an order is no direct one, which would take the units from
---the script. All else is the groups' own, such as how far a unit may go.
---@param groups McpGroups
---@return McpGroups
local function getGroupsForOrders(groups)
	return setmetatable({
		onDirectOrder = function()
			return {}
		end,
	}, { __index = groups }) --[[@as McpGroups]]
end

---@class McpScriptsLibrary how the scripts of all clients are kept, in LuaUI
---@field get fun(name: string): McpLibraryScript?
---@field checkSave fun(name: any, code: string): string? err whether a client may keep the code under the name
---@field save fun(name: string, description: string?, code: string): string? err
---@field addRecords fun(changes: table<string, table<string, integer>>)

---@class McpScript
---@field group string
---@field name string
---@field code string
---@field args table
---@field sandbox McpSandbox
---@field startedFrame integer
---@field wakeFrame number
---@field awaited string? the event it waits for
---@field news table? that event
---@field groupOrders table[] the last one to all of its units, and those queued behind it
---@field unitOrders table<UnitID, table[]> the same for units that got their own since
---@field orders integer in this second
---@field orderSecond integer
---@field messageFrames integer[] when it last told the client something
---@field sliceStart userdata an engine timer
---@field milliseconds number in total
---@field slowest number milliseconds in one frame
---@field problem string? why its last failed order failed

---@class McpScripts
---@field private teamID TeamID
---@field private groups McpGroups
---@field private groupsForOrders McpGroups
---@field private record fun(event: table)
---@field private library McpScriptsLibrary
---@field private byGroup table<string, McpScript>
---@field private usedNames table<string, true> what ran in this match
---@field private changes table<string, table<string, integer>> what the library has yet to add to the records, by name
---@field private savedFrame integer
local Scripts = {}
Scripts.__index = Scripts

---@param teamID TeamID
---@param groups McpGroups
---@param library McpScriptsLibrary
---@return McpScripts
function Scripts.new(teamID, groups, library)
	return setmetatable({
		teamID = teamID,
		groups = groups,
		groupsForOrders = getGroupsForOrders(groups),
		library = library,
		byGroup = {},
		usedNames = {},
		changes = {},
		savedFrame = 0,
	}, Scripts)
end

---To be called before anything else.
---@param record fun(event: table)
function Scripts:connect(record)
	self.record = record
end

---@param since userdata
---@return number
local function getMilliseconds(since)
	return Spring.DiffTimers(Spring.GetTimer(), since, true)
end

---@param x any
---@param z any
---@param radius any
---@param teamID TeamID
---@return table[]? enemies
---@return string? err
local function findEnemies(x, z, radius, teamID)
	if type(x) ~= "number" or type(z) ~= "number" or type(radius) ~= "number" then
		return nil, "x, z and radius must be numbers"
	end
	local enemies = {}
	for _, unitID in ipairs(Troops.GetEnemies(teamID, x, z, radius)) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		local unitType = unitDefID and Troops.GetDefType(unitDefID)
		local unitX, _, unitZ = Spring.GetUnitPosition(unitID)
		enemies[#enemies + 1] = {
			unit_id = unitID,
			name = unitType and unitType.name,
			range = unitType and unitType.range,
			is_building = unitType and not unitType.isMobile,
			x = unitX,
			z = unitZ,
			distance = Troops.GetDistance(unitID, x, z),
		}
	end
	table.sort(enemies, function(a, b)
		return a.distance < b.distance
	end)
	return enemies
end

---@param earlier table[]?
---@param order table
---@return table[] orders
local function addOrder(earlier, order)
	local orders = order.queue and table.copy(earlier or {}) or {}
	if #orders >= MAX_REPEATED then
		table.remove(orders, 1)
	end
	orders[#orders + 1] = order
	return orders
end

---@param script McpScript
---@param order table that worked
---@param unitIDs UnitID[]
---@param isForAll boolean also for units that are away on a direct order
local function rememberOrder(script, order, unitIDs, isForAll)
	if isForAll and not order.queue then
		script.unitOrders = {}
	end
	if isForAll then
		script.groupOrders = addOrder(script.groupOrders, order)
		for unitID, orders in pairs(script.unitOrders) do
			script.unitOrders[unitID] = addOrder(orders, order)
		end
	else
		for _, unitID in ipairs(unitIDs) do
			script.unitOrders[unitID] = addOrder(script.unitOrders[unitID] or script.groupOrders, order)
		end
	end
end

---Has units that carried out a direct order catch up with the rest, since the script may not order them again.
---@param group string
---@param unitIDs UnitID[]
function Scripts:onReturned(group, unitIDs)
	local script = self.byGroup[group]
	if not script then
		return
	end
	for _, unitID in ipairs(unitIDs) do
		local orders = script.unitOrders[unitID] or script.groupOrders
		local canRepeat = orders[1] ~= nil
			and not table.any(orders, function(order)
				-- an attack on a place can be a nuke
				return not CAN_REPEAT[order.command] or (order.command == "attack" and not order.target_id)
			end)
		if canRepeat then
			local copies = {}
			for i, order in ipairs(orders) do
				copies[i] = table.copy(order)
				copies[i].unit_ids = { unitID }
			end
			-- it may fail, such as when the target is dead
			Orders.give_orders(self.teamID, { orders = copies }, self.groupsForOrders)
		end
	end
end

---@private
---@param script McpScript
---@param orders any one order, or a list of them
---@return table[]? results
---@return string? err
function Scripts:giveOrders(script, orders)
	if type(orders) ~= "table" then
		return nil, "it takes an order or a list of orders"
	end
	local mine = self.groups:getScripted(script.group)
	local isMine = table.toSet(mine)
	local copies, isForAll = {}, {}
	for i, order in ipairs(orders.command and { orders } or orders) do
		if type(order) ~= "table" then
			return nil, "an order must be a table"
		elseif order.group ~= nil then
			return nil, "a script commands my_units(), by unit_ids, and no other group"
		elseif order.unit_ids ~= nil and type(order.unit_ids) ~= "table" then
			return nil, "unit_ids must be a list"
		end
		local copy = table.copy(order)
		copy.unit_ids = order.unit_ids
				and table.filterArray(order.unit_ids, function(unitID)
					return isMine[unitID] ~= nil
				end)
			or mine
		copies[i], isForAll[i] = copy, order.unit_ids == nil
	end
	script.orders = script.orders + #copies
	local answer, err = Orders.give_orders(self.teamID, { orders = copies }, self.groupsForOrders)
	if not answer then
		return nil, err
	end
	for i, result in ipairs(answer.results) do
		self.groups:onScriptOrder(copies[i].unit_ids)
		if result.ok then
			rememberOrder(script, copies[i], copies[i].unit_ids, isForAll[i])
		end
		-- without units left it only came too late
		if not result.ok and copies[i].unit_ids[1] then
			script.problem = result.error
		end
	end
	return answer.results
end

---@private
---@param script McpScript
---@param text any
---@return boolean isTold
function Scripts:tell(script, text)
	local frames = script.messageFrames
	local frame = Spring.GetGameFrame()
	if #frames >= MAX_MESSAGES then
		if frame - frames[1] < MESSAGES_FRAMES then
			return false
		end
		table.remove(frames, 1)
	end
	frames[#frames + 1] = frame
	self.record({
		event = "script_message",
		group = script.group,
		script = script.name,
		text = tostring(text):sub(1, MAX_MESSAGE_LENGTH),
	})
	return true
end

---@private
---@param script McpScript
---@return table<string, function>
function Scripts:getFunctions(script)
	local functions = {}
	for _, name in ipairs(QUERIES) do
		functions[name] = function(params)
			if params ~= nil and type(params) ~= "table" then
				return nil, "it takes one table, as in " .. name .. "({unit_id = 5})"
			end
			return Queries[name](self.teamID, params or {})
		end
	end
	functions.get_unit = function(params)
		local unitID = type(params) == "table" and params.unit_id or params
		if type(unitID) ~= "number" then
			return nil, "it takes a unit ID, as in get_unit({unit_id = 5})"
		end
		-- a unit that is gone or out of sight is no mistake, and scripts cannot catch errors
		return (Queries.get_unit(self.teamID, { unit_id = unitID }))
	end
	functions.my_units = function()
		return self.groups:getScripted(script.group)
	end
	functions.enemies_near = function(x, z, radius)
		return findEnemies(x, z, radius, self.teamID)
	end
	functions.give_orders = function(orders)
		return self:giveOrders(script, orders)
	end
	functions.tell = function(text)
		return self:tell(script, text)
	end
	functions.time = function()
		return Spring.GetGameFrame() / GAME_SPEED
	end
	return functions
end

---Starts a script, in place of the one that the group had.
---@param params table with the `code`, or only the `name` of a script in the library
---@return table? result
---@return string? err
function Scripts:run(params)
	local group = params.group
	local isAble, err = self.groups:canScript(group)
	if not isAble then
		return nil, err
	elseif params.args ~= nil and type(params.args) ~= "table" then
		return nil, "args must be an object"
	elseif not self.byGroup[group] and table.count(self.byGroup) >= MAX_SCRIPTS then
		return nil, "You run " .. MAX_SCRIPTS .. " scripts already; stop one"
	elseif type(params.name) ~= "string" or #params.name > MAX_NAME_LENGTH then
		return nil, "name must have up to " .. MAX_NAME_LENGTH .. " characters"
	end
	local frame = Spring.GetGameFrame()
	if frame <= 0 then
		return nil, "The game has not started"
	end
	local code = params.code
	if code ~= nil then
		local saveErr = self.library.checkSave(params.name, code)
		if saveErr then
			return nil, saveErr
		end
	else
		local saved = self.library.get(params.name)
		if not saved then
			return nil, "The library has no script " .. params.name .. ". Give its code, or see list_scripts"
		elseif not saved.isEnabled then
			return nil, "The player turned the script " .. params.name .. " off"
		end
		code = saved.code
	end
	local script, syntaxErr = self:load(group, params.name, code, params.args or {})
	if not script then
		return nil, syntaxErr
	end
	local notSaved = params.code and self.library.save(params.name, params.description, code)
	self:count(script.name, "runs", 1)
	if not self.usedNames[script.name] then
		self.usedNames[script.name] = true
		self:count(script.name, "matches", 1)
	end
	self.groups:callTogether(group)
	-- its first steps, so that most mistakes show in the answer to the call that made them
	local state, reason = self:step(script, frame)
	if state == "failed" then
		return nil, reason
	end
	return {
		group = group,
		script = script.name,
		state = state == "ended" and "ended" or "running",
		problem = script.problem,
		not_saved = notSaved,
	}
end

---Gives the group a script that has yet to take its first step.
---@private
---@param group string
---@param name string
---@param code string
---@param args table
---@return McpScript? script
---@return string? err
function Scripts:load(group, name, code, args)
	local frame = Spring.GetGameFrame()
	local script = {
		group = group,
		name = name,
		code = code,
		args = args,
		startedFrame = frame,
		wakeFrame = frame,
		groupOrders = {},
		unitOrders = {},
		orders = 0,
		orderSecond = 0,
		messageFrames = {},
		milliseconds = 0,
		slowest = 0,
	}
	local function shouldPause()
		return script.orders >= MAX_ORDERS_PER_SECOND or getMilliseconds(script.sliceStart) > MAX_SLICE
	end
	local sandbox, err = Sandbox.new(code, self:getFunctions(script), { args = args }, EVENTS, shouldPause)
	if not sandbox then
		return nil, err
	end
	script.sandbox = sandbox
	self.byGroup[group] = script
	self.groups:setScripted(group, true)
	return script
end

---For a saved game.
---@return table state without the code
---@return table<string, string> codes by group
function Scripts:export()
	local running, codes = {}, {}
	for group, script in pairs(self.byGroup) do
		running[group] = { name = script.name, args = script.args }
		codes[group] = script.code
	end
	return { running = running, usedNames = self.usedNames }, codes
end

---Starts the scripts of a saved game from their beginning, since how far they were cannot be saved. To be called after the
---groups have been imported.
---@param state table from export
---@param codes table<string, string>
function Scripts:import(state, codes)
	self.usedNames = state.usedNames
	for _, group in ipairs(table.sortedKeys(state.running)) do
		local kept = state.running[group]
		local inLibrary = self.library.get(kept.name)
		local problem
		if inLibrary and not inLibrary.isEnabled then
			problem = "The player turned the script off"
		elseif not codes[group] then
			problem = "The saved game has no code for it. Run it again"
		elseif self.groups:canScript(group) then
			problem = select(2, self:load(group, kept.name, codes[group], kept.args))
		end
		if problem then
			self.record({ event = "script_ended", group = group, script = kept.name, problem = problem })
		end
	end
end

---@private
---@param name string
---@param field string of the record
---@param change number
function Scripts:count(name, field, change)
	local changes = table.ensureTable(self.changes, name)
	changes[field] = (changes[field] or 0) + math.floor(change)
end

---@private
function Scripts:saveRecords()
	if next(self.changes) then
		self.library.addRecords(self.changes)
		self.changes = {}
	end
end

---@param hasWon boolean
function Scripts:onGameOver(hasWon)
	for name in pairs(self.usedNames) do
		self:count(name, hasWon and "won" or "lost", 1)
	end
	self:saveRecords()
end

---@private
---@param unitID UnitID
---@param field "destroyed"|"losses"
---@param metal number
function Scripts:countMetal(unitID, field, metal)
	local group = self.groups:getScriptGroup(unitID)
	local script = group and self.byGroup[group]
	if script then
		self:count(script.name, field, metal)
	end
end

---@param attackerID UnitID one of the team's
---@param metal number in what it destroyed
function Scripts:onKill(attackerID, metal)
	self:countMetal(attackerID, "destroyed", metal)
end

---To be called before the unit's group forgets it.
---@param unitID UnitID one of the team's
---@param metal number
function Scripts:onLoss(unitID, metal)
	self:countMetal(unitID, "losses", metal)
end

---@param params table
---@return table? result
---@return string? err
function Scripts:stop(params)
	if not self.byGroup[params.group] then
		return nil, "No script runs for " .. tostring(params.group)
	end
	self:remove(params.group)
	return { group = params.group, state = "stopped" }
end

---@param group string
function Scripts:onStoppedByPlayer(group)
	local script = self.byGroup[group]
	if script then
		self:remove(group)
		self.record({
			event = "script_ended",
			group = group,
			script = script.name,
			problem = "The player stopped it. Do not start it again unless they ask",
		})
	end
end

---@private
---@param group string
function Scripts:remove(group)
	self.byGroup[group] = nil
	self.groups:setScripted(group, false)
end

---@return table[] running
function Scripts:list()
	local rows = {}
	for i, group in ipairs(table.sortedKeys(self.byGroup)) do
		local script = self.byGroup[group]
		rows[i] = {
			group = group,
			script = script.name,
			units = #self.groups:getScripted(group),
			seconds = math.floor((Spring.GetGameFrame() - script.startedFrame) / GAME_SPEED),
			slowest_ms = math.ceil(script.slowest * 10) / 10,
			problem = script.problem,
		}
	end
	return rows
end

---@private
---@param script McpScript
---@param frame integer
---@return "paused"|"ended"|"failed" state
---@return any err
function Scripts:step(script, frame)
	local second = math.floor(frame / GAME_SPEED)
	if script.orderSecond ~= second then
		script.orderSecond, script.orders = second, 0
	end
	local news = script.news
	script.news, script.awaited = nil, nil
	script.sliceStart = Spring.GetTimer()
	local state, result, event = script.sandbox:resume(news)
	local spent = getMilliseconds(script.sliceStart)
	script.milliseconds, script.slowest = script.milliseconds + spent, math.max(script.slowest, spent)
	if state == "paused" then
		script.awaited = event
		script.wakeFrame = frame + math.max(1, (result or 0) * GAME_SPEED)
		if script.orders >= MAX_ORDERS_PER_SECOND then
			script.wakeFrame = math.max(script.wakeFrame, (second + 1) * GAME_SPEED)
		end
	else
		if state == "failed" then
			self:count(script.name, "failed", 1)
		end
		self:remove(script.group)
	end
	return state, result
end

---To be called once a frame.
---@param frame integer
---@param milliseconds number that all scripts together may take; those left over go first in the next frame
function Scripts:tick(frame, milliseconds)
	-- a match can end without notice, when the player leaves
	if frame - self.savedFrame >= SAVE_FRAMES then
		self.savedFrame = frame
		self:saveRecords()
	end
	local due = {}
	for _, script in pairs(self.byGroup) do
		if frame >= script.wakeFrame and not self.groups:isAway(script.group) then
			due[#due + 1] = script
		end
	end
	table.sort(due, function(a, b)
		if a.wakeFrame ~= b.wakeFrame then
			return a.wakeFrame < b.wakeFrame
		end
		return a.group < b.group
	end)
	local start = Spring.GetTimer()
	for _, script in ipairs(due) do
		if not self.groups:isScripted(script.group) then -- the group is gone
			self:remove(script.group)
		else
			local state, err = self:step(script, frame)
			if state == "failed" then
				self.record({ event = "script_failed", group = script.group, script = script.name, error = err })
			elseif state == "ended" then
				self.record({
					event = "script_ended",
					group = script.group,
					script = script.name,
					problem = script.problem,
				})
			end
		end
		if getMilliseconds(start) > milliseconds then
			return
		end
	end
end

---Wakes the scripts that wait for this.
---@param event table
function Scripts:onEvent(event)
	for _, script in pairs(self.byGroup) do
		if script.awaited == event.event and not script.news then
			script.news = table.copy(event) -- the updates change theirs
			script.wakeFrame = 0
		end
	end
end

return Scripts
