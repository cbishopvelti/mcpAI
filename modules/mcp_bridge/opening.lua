-- What a client needs for its first orders. It comes with the news that the match has started, because each question that
-- an LLM has to ask first leaves its commander idle for some seconds more.

local UnitKinds = require("modules/mcp_bridge/unit_kinds")

local MAX_SPOTS = 8

---@param position { x: number, z: number }
---@param spots integer[][]
---@return integer[][] nearest the nearest first
local function findNearest(position, spots)
	local nearest = {}
	for i, spot in ipairs(spots) do
		nearest[i] = spot
	end
	table.sort(nearest, function(a, b)
		return math.distance2dSquared(a[1], a[2], position.x, position.z)
			< math.distance2dSquared(b[1], b[2], position.x, position.z)
	end)
	for i = #nearest, MAX_SPOTS + 1, -1 do
		nearest[i] = nil
	end
	return nearest
end

local Opening = {}

---To be called as the team.
---@param teamID TeamID
---@param queries table the methods get_unit and get_map
---@return table? opening nil when the team has no builder
function Opening.Describe(teamID, queries)
	local builders = {}
	for _, unitID in ipairs(Spring.GetTeamUnits(teamID)) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		local unit = unitDefID and UnitKinds.NeedsOrders(unitDefID) and queries.get_unit(teamID, { unit_id = unitID })
		if unit then
			builders[#builders + 1] = {
				unit_id = unitID,
				name = unit.name,
				x = unit.x,
				z = unit.z,
				build_options = unit.build_options,
			}
		end
	end
	if not builders[1] then
		return nil
	end
	local map = queries.get_map(teamID) or {}
	local spots = findNearest(builders[1], map.metal_spots and map.metal_spots.free or {})
	return {
		builders = builders,
		metal_map = map.metal_map,
		metal_spots = spots[1] and spots or nil,
		wind_min = map.wind_min,
		wind_max = map.wind_max,
	}
end

return Opening
