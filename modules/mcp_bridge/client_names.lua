local MAX_LENGTH = 40
local DEFAULT = "MCP client"

local ClientNames = {}

---@param wanted string what the client calls itself
---@param isTaken table<string, boolean>
---@return string name unique, and fit for the screen, where control characters change the colour
function ClientNames.MakeUnique(wanted, isTaken)
	local base = wanted:gsub("[^\32-\126]", ""):sub(1, MAX_LENGTH):match("^%s*(.-)%s*$")
	if base == "" then
		base = DEFAULT
	end
	local name, number = base, 1
	while isTaken[name] do
		number = number + 1
		name = base .. " " .. number
	end
	return name
end

return ClientNames
