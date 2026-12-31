-- Runs Lua that an LLM wrote. It reaches only what it is given here, and is stopped when it works too long without a pause.
-- Runs in the gadget's unsynced half.

local MAX_SOURCE = 16000 -- characters
local MAX_STEPS = 500000 -- instructions between two pauses, some milliseconds
local MAX_GROWTH = 16 * 1024 -- KiB of memory between two pauses
local MAX_TEXT = 2000 -- characters that `string.format` and the like may return
local STEPS_PER_CHECK = 1000
-- A few joins double a text many times over, so a script that joins texts is looked at more often.
local STEPS_PER_CHECK_WITH_JOINS = 10
local BYTECODE = "\27"

local realString = string
local stringMeta = getmetatable("")
local stringMethods = stringMeta.__index

local function limitText(text)
	if #text > MAX_TEXT then
		error("a text is over " .. MAX_TEXT .. " characters", 3)
	end
	return text
end

-- Without patterns and `rep`, which can run for minutes inside one instruction.
local SAFE_STRING = {
	format = function(pattern, ...)
		return limitText(realString.format(limitText(pattern), ...))
	end,
	sub = realString.sub,
	lower = realString.lower,
	upper = realString.upper,
	len = realString.len,
	find = function(text, part, from)
		return realString.find(text, part, from, true)
	end,
}

---@param value any
---@return any
local function copy(value)
	if type(value) ~= "table" then
		return value
	end
	local result = {}
	for key, item in pairs(value) do
		result[key] = copy(item)
	end
	return result
end

local function newEnvironment()
	return {
		assert = assert,
		error = error,
		ipairs = ipairs,
		next = next,
		pairs = pairs,
		select = select,
		tonumber = tonumber,
		tostring = tostring,
		type = type,
		unpack = unpack,
		string = copy(SAFE_STRING),
		math = {
			abs = math.abs,
			atan2 = math.atan2,
			ceil = math.ceil,
			cos = math.cos,
			floor = math.floor,
			huge = math.huge,
			max = math.max,
			min = math.min,
			pi = math.pi,
			random = math.random,
			sin = math.sin,
			sqrt = math.sqrt,
		},
		table = { insert = table.insert, remove = table.remove, sort = table.sort },
	}
end

---@class McpSandbox
---@field private thread thread
---@field private checkEvery integer
---@field private steps integer since the last pause
---@field private isInGame boolean whether it is inside a function of the game, which must not be cut short
---@field private memory number KiB, at the last pause
local Sandbox = {}
Sandbox.__index = Sandbox

---@param source string
---@param functions table<string, fun(...: any): any> what the script may call; results are copied, and errors are the script's
---@param values table<string, any>
---@param events table<string, boolean> what the script may wait for
---@param shouldPause fun(): boolean asked after each call
---@return McpSandbox? sandbox
---@return string? err
function Sandbox.new(source, functions, values, events, shouldPause)
	if type(source) ~= "string" or source:sub(1, 1) == BYTECODE then
		return nil, "code must be Lua source text"
	elseif #source > MAX_SOURCE then
		return nil, "code is over " .. MAX_SOURCE .. " characters"
	end
	local self = setmetatable({ steps = 0, isInGame = false, memory = 0 }, Sandbox)
	local env = newEnvironment()
	for name, value in pairs(values) do
		env[name] = copy(value)
	end
	for name, run in pairs(functions) do
		env[name] = function(...)
			self:enterGame()
			local ran, result, err = pcall(run, ...)
			result = ran and copy(result) or result
			self:leaveGame()
			if not ran or err then
				error(name .. ": " .. tostring(ran and err or result), 2)
			end
			if shouldPause() then
				coroutine.yield()
			end
			return result
		end
	end
	---@param seconds number?
	env.wait = function(seconds)
		coroutine.yield(tonumber(seconds) or 0)
	end
	---@param event string
	---@param seconds number? for ever by default
	---@return table? news nil when the time is over
	env.wait_for = function(event, seconds)
		if not events[event] then
			error("wait_for: there is no event " .. tostring(event), 2)
		end
		return copy(coroutine.yield(tonumber(seconds) or math.huge, event))
	end

	local chunk, err = loadstring(source, "=script")
	if not chunk then
		return nil, err
	end
	self.checkEvery = source:find("..", 1, true) and STEPS_PER_CHECK_WITH_JOINS or STEPS_PER_CHECK
	self.thread = coroutine.create(setfenv(chunk, env))
	return self
end

---@private
function Sandbox:enterGame()
	self.isInGame = true
	stringMeta.__index = stringMethods
end

---@private
function Sandbox:leaveGame()
	self.isInGame = false
	stringMeta.__index = SAFE_STRING
end

---Runs the script to its next pause.
---@param value any what the pause returns to it
---@return "paused"|"ended"|"failed" state
---@return any secondsOrErr
---@return string? event
function Sandbox:resume(value)
	self.steps, self.memory = 0, collectgarbage("count")
	debug.sethook(self.thread, function()
		self.steps = self.steps + self.checkEvery
		if self.isInGame then
			return
		elseif self.steps > MAX_STEPS then
			error("worked too long without wait()", 2)
		elseif collectgarbage("count") - self.memory > MAX_GROWTH then
			error("used too much memory without wait()", 2)
		end
	end, "", self.checkEvery)
	self:leaveGame()
	local ran, result, event = coroutine.resume(self.thread, value)
	self:enterGame()
	debug.sethook(self.thread)
	if not ran then
		return "failed", tostring(result)
	elseif coroutine.status(self.thread) == "dead" then
		return "ended"
	end
	return "paused", result, event
end

return Sandbox
