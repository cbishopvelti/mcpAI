-- An order on its way from unsynced to synced code, as a Lua message. Any player can send one, so decoding trusts
-- nothing.

local PREFIX = "mcp_order|"
-- `finish` is no option of the engine: the synced half has the units finish the building they are at first
local OPTION_NAMES = { shift = true, ctrl = true, alt = true, meta = true, finish = true }

---@param text string numbers separated by commas
---@return number[]? numbers nil when one of them is not a finite number
local function readNumbers(text)
	local numbers = {}
	for word in text:gmatch("[^,]+") do
		local number = tonumber(word)
		if not number or number ~= number or math.abs(number) == math.huge then
			return nil
		end
		numbers[#numbers + 1] = number
	end
	return numbers
end

---@param numbers number[]
---@return string
local function writeNumbers(numbers)
	local words = {}
	for i, number in ipairs(numbers) do
		words[i] = string.format(number % 1 == 0 and "%d" or "%.3f", number)
	end
	return table.concat(words, ",")
end

local OrderMessage = {}

---@class McpOrder
---@field teamID TeamID
---@field unitIDs UnitID[]
---@field commandID integer
---@field params number[]
---@field options string[]

---@param order McpOrder
---@return string
function OrderMessage.Encode(order)
	return PREFIX
		.. table.concat({
			order.teamID,
			order.commandID,
			table.concat(order.options, ","),
			writeNumbers(order.unitIDs),
			writeNumbers(order.params),
		}, "|")
end

---@param message string
---@return McpOrder? order nil when the message is something else, or malformed
function OrderMessage.Decode(message)
	if message:sub(1, #PREFIX) ~= PREFIX then
		return nil
	end
	local teamID, commandID, options, unitIDs, params =
		message:sub(#PREFIX + 1):match("^(%d+)|(%-?%d+)|([%a,]*)|([%d,]+)|([^|]*)$")
	if not teamID then
		return nil
	end
	local order = {
		teamID = tonumber(teamID),
		commandID = tonumber(commandID),
		unitIDs = readNumbers(unitIDs),
		params = readNumbers(params),
		options = {},
	}
	for option in options:gmatch("%a+") do
		if not OPTION_NAMES[option] then
			return nil
		end
		order.options[#order.options + 1] = option
	end
	if not order.unitIDs or not order.params or (order.commandID < 0 and not UnitDefs[-order.commandID]) then
		return nil
	end
	return order
end

return OrderMessage
