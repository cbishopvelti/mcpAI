-- Turns tables into text and back, for what a saved game keeps. Unlike JSON it takes any key, infinity, and a table that
-- is in several places, which is one table again afterwards.

local Snapshot = {}

---@param number number
---@return string
local function writeNumber(number)
	if number == math.huge then
		return "+"
	elseif number == -math.huge then
		return "-"
	end
	return string.format(number % 1 == 0 and "n%d;" or "n%.3f;", number)
end

---@param value any
---@param pieces string[]
---@param seen table<table, integer> the place of each table in the order in which they begin
---@param count integer tables so far
---@return integer count
local function write(value, pieces, seen, count)
	local kind = type(value)
	if kind == "table" then
		if seen[value] then
			pieces[#pieces + 1] = "r" .. seen[value] .. ";"
			return count
		end
		count = count + 1
		seen[value] = count
		pieces[#pieces + 1] = "{"
		for key, content in pairs(value) do
			count = write(key, pieces, seen, count)
			count = write(content, pieces, seen, count)
		end
		pieces[#pieces + 1] = "}"
	elseif kind == "string" then
		pieces[#pieces + 1] = "s" .. #value .. ":" .. value
	elseif kind == "number" then
		pieces[#pieces + 1] = writeNumber(value)
	elseif kind == "boolean" then
		pieces[#pieces + 1] = value and "t" or "f"
	else
		error("a snapshot cannot hold a " .. kind)
	end
	return count
end

---@param value any
---@return string
function Snapshot.Encode(value)
	local pieces = {}
	write(value, pieces, {}, 0)
	return table.concat(pieces)
end

---@param text string
---@param position integer
---@param tables table[]
---@return any value
---@return integer position after it
local function read(text, position, tables)
	local mark = text:sub(position, position)
	position = position + 1
	if mark == "{" then
		local result = {}
		tables[#tables + 1] = result
		while text:sub(position, position) ~= "}" do
			local key, value
			key, position = read(text, position, tables)
			value, position = read(text, position, tables)
			result[key] = value
		end
		return result, position + 1
	elseif mark == "s" then
		local length, first = text:match("^(%d+):()", position)
		local last = first + tonumber(length) - 1
		return text:sub(first, last), last + 1
	elseif mark == "n" or mark == "r" then
		local number, after = text:match("^([^;]+);()", position)
		number = tonumber(number)
		return mark == "n" and number or tables[number], after
	elseif mark == "+" then
		return math.huge, position
	elseif mark == "-" then
		return -math.huge, position
	elseif mark == "t" or mark == "f" then
		return mark == "t", position
	end
	error("the snapshot is damaged at " .. position)
end

---@param text string?
---@return any value nil when the text is no snapshot
function Snapshot.Decode(text)
	if not text then
		return nil
	end
	local isRead, value = pcall(read, text, 1, {})
	return isRead and value or nil
end

return Snapshot
