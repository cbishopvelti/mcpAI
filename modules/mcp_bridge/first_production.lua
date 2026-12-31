-- What new factories are to make first. The client says so when it orders the factory, so that none stands idle until the
-- client hears that it is finished.

local SAME_PLACE = 16 -- elmos

---@class McpProduction
---@field name string
---@field count integer?

---@class McpPlannedFactory
---@field name string
---@field x number
---@field z number
---@field produce McpProduction[]

-- in GG because every file that includes this one gets its own copy
---@type table<TeamID, McpPlannedFactory[]>
local planned = table.ensureTable(GG, "mcpFirstProduction")

local FirstProduction = {}

---@param teamID TeamID
---@param name string of the factory
---@param x number
---@param z number
---@return McpProduction[]? produce what was planned for the factory at this place, which is then forgotten
function FirstProduction.Take(teamID, name, x, z)
	local factories = planned[teamID] or {}
	for i, factory in ipairs(factories) do
		if factory.name == name and math.abs(factory.x - x) <= SAME_PLACE and math.abs(factory.z - z) <= SAME_PLACE then
			return table.remove(factories, i).produce
		end
	end
end

---@param teamID TeamID
---@param name string of the factory
---@param x number
---@param z number
---@param produce McpProduction[]? nil when the client left it open, which also ends an earlier plan for this place
function FirstProduction.Plan(teamID, name, x, z, produce)
	FirstProduction.Take(teamID, name, x, z)
	if produce then
		local factories = table.ensureTable(planned, teamID)
		factories[#factories + 1] = { name = name, x = x, z = z, produce = produce }
	end
end

---For a saved game.
---@param teamID TeamID
---@return McpPlannedFactory[]
function FirstProduction.Export(teamID)
	return planned[teamID] or {}
end

---@param teamID TeamID
---@param factories McpPlannedFactory[]? nil for a client that begins anew
function FirstProduction.Import(teamID, factories)
	planned[teamID] = factories
end

return FirstProduction
