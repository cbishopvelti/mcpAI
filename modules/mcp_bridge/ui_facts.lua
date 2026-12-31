-- What only LuaUI knows of the game, here for Beyond All Reason. zero_k/ui_facts.lua stands in for this file in Zero-K.

local UiFacts = { IS_ZERO_K = false }

---@class McpSpotFinder
---@field isMetalMap boolean
---@field allMetalSpots table[]
---@field allGeoSpots table[]
---@field GetBuildingPositions fun(spot: table, unitDefID: UnitDefID, facing: integer, isBlockedLeftOut: boolean): table[]

---@return McpSpotFinder? finder nil until the spots are known
function UiFacts.GetSpotFinder()
	return WG.resource_spot_finder
end

---@param unitDefID UnitDefID
---@return string title
---@return string description
function UiFacts.GetUnitText(unitDefID)
	local unitDef = UnitDefs[unitDefID]
	return unitDef.translatedHumanName or unitDef.name, unitDef.translatedTooltip or ""
end

return UiFacts
