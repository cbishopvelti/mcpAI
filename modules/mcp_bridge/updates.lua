-- Decides when the server gets an update, and which events it carries.

local MAX_EVENTS = 200
local MERGE_CELL_SIZE = 512 -- elmos
local MAX_ATTACKERS = 10
local MINOR_HITS = 3 -- this many hits on a minor building are worth waking for

local EVENT_NAMES = {
	game_start = true,
	game_over = true,
	unit_finished = true,
	unit_destroyed = true,
	unit_idle = true,
	army_idle = true,
	factory_blocked = true,
	under_attack = true,
	commander_threatened = true,
	fell_back = true,
	heavy_losses = true,
	outmatched = true,
	enemy_spotted = true,
	enemy_destroyed = true,
	resource_low = true,
	resource_full = true,
	metal_piling_up = true,
	standing_order_fired = true,
	standing_order_ended = true,
	group_empty = true,
	script_message = true,
	script_failed = true,
	script_ended = true,
	missile_ready = true,
	missile_launched = true,
	missile_result = true,
	enemy_nuke_launched = true,
	enemy_nuke_result = true,
}

-- These do not wait for the least time between updates.
local URGENT = {
	game_start = true,
	commander_threatened = true,
	heavy_losses = true,
	outmatched = true,
	enemy_nuke_launched = true,
	missile_result = true,
}

-- The first of these in a place is news that does not wait either. Those that follow in the same fight do.
local ALARMS = { under_attack = true, unit_destroyed = true }
local FIGHT_RADIUS = 700 -- elmos, so that a raid beside a long front is a fight of its own
local FIGHT_SECONDS = 30 -- without a hit, after which the next one is a new fight

-- While the client steers a fight itself
local MICRO_INTERVAL, MICRO_GAP = 5, 1 -- seconds
local MAX_MICRO_SECONDS = 300

local UNTIL_ORDERED = { unit_idle = true, army_idle = true } -- no news once the unit has orders again

local MERGED = { enemy_nuke_launched = true }
local MERGED_BY_AREA = { under_attack = true }
local MERGED_BY_ORDER = { standing_order_fired = true }
local MERGED_BY_AREA_AND_NAME = { unit_destroyed = true, enemy_spotted = true, enemy_destroyed = true }

-- Fractions of storage. A state ends further out than it begins, so a level on the edge is reported once.
local LOW_BEGINS, LOW_ENDS = 0.02, 0.1
local FULL_BEGINS, FULL_ENDS = 0.98, 0.9

local LIMITS = {
	interval_seconds = { min = 5, max = 600 },
	min_gap_seconds = { min = 1, max = 120 },
}

---@class McpUpdates
---@field private callbacks McpUpdatesCallbacks
---@field private settings { interval_seconds: number, min_gap_seconds: number, wake_on: string[] }
---@field private wakes table<string, boolean>
---@field private events table[]
---@field private mergeable table<string, table>
---@field private minor table<table, boolean> attacks on nothing but minor buildings
---@field private dropped integer
---@field private wakePending boolean
---@field private isUrgent boolean
---@field private lastSentFrame integer
---@field private fights { x: number, z: number, frame: integer }[] with the frame of the last hit
---@field private microUntil integer frame
---@field private resourceStates table<string, "low"|"full"|nil>
local Updates = {}
Updates.__index = Updates

---@class McpUpdatesCallbacks
---@field getSummary fun(): table
---@field isIdle fun(unitID: UnitID): boolean
---@field send fun(message: table)
---@field getOpening fun(): table? what the client needs for its first orders

---@param callbacks McpUpdatesCallbacks
---@return McpUpdates
function Updates.new(callbacks)
	local self = setmetatable({
		callbacks = callbacks,
		settings = { interval_seconds = 60, min_gap_seconds = 20, wake_on = {} },
		resourceStates = {},
		lastSentFrame = 0,
		fights = {},
		microUntil = 0,
	}, Updates)
	self:clear()
	self:configure({
		wake_on = {
			"game_start",
			"game_over",
			"under_attack",
			"commander_threatened",
			"fell_back",
			"heavy_losses",
			"outmatched",
			"unit_idle",
			"army_idle",
			"unit_destroyed",
			"factory_blocked",
			"metal_piling_up",
			"standing_order_ended",
			"group_empty",
			"script_message",
			"script_failed",
			"script_ended",
			"missile_ready",
			"missile_launched",
			"missile_result",
			"enemy_nuke_launched",
			"enemy_nuke_result",
		},
	})
	return self
end

function Updates:clear()
	self.events = {}
	self.mergeable = {}
	self.minor = {}
	self.dropped = 0
	self.wakePending = false
	self.isUrgent = false
end

---@param frame integer
function Updates:restart(frame)
	self:clear()
	self.resourceStates = {}
	self.fights = {}
	self.lastSentFrame = frame
end

---Has updates come fast for a while, and then as before by itself.
---@param seconds any 0 ends it
---@param frame integer
---@return string? err
function Updates:setMicro(seconds, frame)
	if type(seconds) ~= "number" or seconds < 0 or seconds > MAX_MICRO_SECONDS then
		return "micro_seconds must be a number from 0 to " .. MAX_MICRO_SECONDS
	end
	self.microUntil = frame + seconds * Game.gameSpeed
end

---@param params table
---@return table? settings
---@return string? err
function Updates:configure(params)
	for name, limit in pairs(LIMITS) do
		local value = params[name]
		if value ~= nil and (type(value) ~= "number" or value < limit.min or value > limit.max) then
			return nil, string.format("%s must be a number from %d to %d", name, limit.min, limit.max)
		end
	end
	local wakeOn = params.wake_on
	if wakeOn ~= nil then
		if type(wakeOn) ~= "table" then
			return nil, "wake_on must be a list of event names"
		end
		for _, name in ipairs(wakeOn) do
			if not EVENT_NAMES[name] then
				return nil, "Unknown event in wake_on: " .. tostring(name)
			end
		end
		self.settings.wake_on = wakeOn
		self.wakes = {}
		for _, name in ipairs(wakeOn) do
			self.wakes[name] = true
		end
	end
	self.settings.interval_seconds = params.interval_seconds or self.settings.interval_seconds
	self.settings.min_gap_seconds = params.min_gap_seconds or self.settings.min_gap_seconds
	return self.settings
end

---@return table settings as configure takes them
function Updates:getSettings()
	return self.settings
end

local function mergeKey(event)
	local name = event.event
	if MERGED[name] then
		return name
	end
	if MERGED_BY_ORDER[name] then
		return name .. ":" .. event.order .. ":" .. event.group
	end
	if not MERGED_BY_AREA[name] and not MERGED_BY_AREA_AND_NAME[name] then
		return
	end
	local cellX = math.floor((event.x or 0) / MERGE_CELL_SIZE)
	local cellZ = math.floor((event.z or 0) / MERGE_CELL_SIZE)
	local key = name .. ":" .. cellX .. ":" .. cellZ
	return MERGED_BY_AREA_AND_NAME[name] and (key .. ":" .. tostring(event.name)) or key
end

---Adds who did it to an event, which may stand for several hits.
---@param event table
---@param attacker table without a `unit_id` for one that the team does not know
local function addAttacker(event, attacker)
	if not attacker.unit_id then
		local unknown = type(event.unknown_attacker) == "table" and event.unknown_attacker or {}
		if attacker.direction then
			unknown[attacker.direction] = math.max(unknown[attacker.direction] or 0, attacker.min_range)
		end
		event.unknown_attacker = next(unknown) and unknown or true
		return
	end
	event.attackers = event.attackers or {}
	for _, earlier in ipairs(event.attackers) do
		if earlier.unit_id == attacker.unit_id then
			return
		end
	end
	if #event.attackers < MAX_ATTACKERS then
		event.attackers[#event.attackers + 1] = attacker
	end
end

---@private
---@param x number
---@param z number
---@param frame integer
---@return boolean isNew whether this hit begins a fight
function Updates:noteFight(x, z, frame)
	for i = #self.fights, 1, -1 do
		local fight = self.fights[i]
		if frame - fight.frame > FIGHT_SECONDS * Game.gameSpeed then
			table.remove(self.fights, i)
		elseif (fight.x - x) ^ 2 + (fight.z - z) ^ 2 <= FIGHT_RADIUS ^ 2 then
			fight.x, fight.z, fight.frame = x, z, frame -- it may move
			return false
		end
	end
	self.fights[#self.fights + 1] = { x = x, z = z, frame = frame }
	return true
end

---@private
---@param event table an earlier one, if this hit was merged into that
---@param x number?
---@param z number?
---@param frame integer
function Updates:raiseAlarm(event, x, z, frame)
	if not ALARMS[event.event] or not self.wakes[event.event] or not x or not z then
		return
	end
	local isWorthIt = not self.minor[event] or event.count >= MINOR_HITS
	if isWorthIt and self:noteFight(x, z, frame) then
		self:hurry()
	end
end

---@param event table `event`, plus the fields the protocol lists for it; `name` instead of `names`, and one
--- `attacker` for `attackers`
---@param frame integer
---@param isMinor boolean? for an attack on a building that matters little
function Updates:record(event, frame, isMinor)
	if self.wakes[event.event] then
		self.wakePending = true
		self.isUrgent = self.isUrgent or URGENT[event.event] or false
	end

	local attacker = event.attacker
	event.attacker = nil
	local key = mergeKey(event)
	local earlier = key and self.mergeable[key]
	if attacker then
		addAttacker(earlier or event, attacker)
	end
	if earlier then
		if not isMinor then
			self.minor[earlier] = nil
		end
		earlier.count = earlier.count + 1
		if earlier.names and not table.contains(earlier.names, event.name) then
			earlier.names[#earlier.names + 1] = event.name
		end
		self:raiseAlarm(earlier, event.x, event.z, frame)
		return
	end

	self.minor[event] = (isMinor and key) and true or nil -- only merged events count their hits
	event.frame = frame
	event.time = math.floor(frame / Game.gameSpeed)
	if key then
		event.count = 1
		self.mergeable[key] = event
		if MERGED_BY_AREA[event.event] or MERGED_BY_ORDER[event.event] then
			event.names = { event.name }
			event.name = nil
		end
	end
	if #self.events >= MAX_EVENTS then
		-- the merge table may still point at the discarded event, which then only loses its count
		table.remove(self.events, 1)
		self.dropped = self.dropped + 1
	end
	self.events[#self.events + 1] = event
	self:raiseAlarm(event, event.x, event.z, frame)
end

---Sends the next update without waiting for the least time between two, if an event is still worth it.
function Updates:hurry()
	self.isUrgent = true
end

---@param resource "metal"|"energy"
---@param current number
---@param storage number
---@param frame integer
---@param getDemand fun(): table<string, number>? what wants most of it
function Updates:checkResource(resource, current, storage, frame, getDemand)
	if storage <= 0 then
		return
	end
	local fraction = current / storage
	local state = self.resourceStates[resource]
	if (state == "low" and fraction > LOW_ENDS) or (state == "full" and fraction < FULL_ENDS) then
		state = nil
	end
	if state == nil then
		if fraction < LOW_BEGINS then
			state = "low"
		elseif fraction > FULL_BEGINS then
			state = "full"
		end
		if state then
			local wantedBy = state == "low" and getDemand() or nil
			self:record({ event = "resource_" .. state, resource = resource, wanted_by = wantedBy }, frame)
		end
	end
	self.resourceStates[resource] = state
end

---@param reason "schedule"|"event"
---@param frame integer
function Updates:send(reason, frame)
	local events = {}
	local opening
	for _, event in ipairs(self.events) do
		if event.event == "game_start" then
			opening = self.callbacks.getOpening()
		end
		if not UNTIL_ORDERED[event.event] or self.callbacks.isIdle(event.unit_id) then
			events[#events + 1] = event
		end
	end
	self.callbacks.send({
		type = "update",
		reason = reason,
		summary = self.callbacks.getSummary(),
		events = events,
		dropped_events = self.dropped,
		opening = opening,
	})
	self:clear()
	self.lastSentFrame = frame
end

---@private
---@param event table
---@return boolean
function Updates:isWaking(event)
	if not self.wakes[event.event] or (self.minor[event] and event.count < MINOR_HITS) then
		return false
	end
	return not UNTIL_ORDERED[event.event] or self.callbacks.isIdle(event.unit_id)
end

---@private
---@return boolean
function Updates:hasWakingEvent()
	for _, event in ipairs(self.events) do
		if self:isWaking(event) then
			return true
		end
	end
	return false
end

---@param frame integer
function Updates:tick(frame)
	local elapsed = (frame - self.lastSentFrame) / Game.gameSpeed
	local interval, gap = self.settings.interval_seconds, self.settings.min_gap_seconds
	if frame < self.microUntil then
		interval, gap = math.min(interval, MICRO_INTERVAL), math.min(gap, MICRO_GAP)
	end
	if self.wakePending and (self.isUrgent or elapsed >= gap) then
		self.wakePending = self:hasWakingEvent()
		if self.wakePending then
			self:send("event", frame)
			return
		end
		self.isUrgent = false
	end
	if elapsed >= interval then
		self:send("schedule", frame)
	end
end

return Updates
