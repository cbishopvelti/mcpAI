-- What only LuaUI knows of Zero-K. The functions are described in ../ui_facts.lua.

local UiFacts = { IS_ZERO_K = true }

local geoSpots -- does not change during a match

---@return { x: number, z: number }[]
local function getGeoSpots()
	if not geoSpots then
		geoSpots = {}
		for _, featureID in ipairs(Spring.GetAllFeatures()) do
			if FeatureDefs[Spring.GetFeatureDefID(featureID)].geoThermal then
				local x, _, z = Spring.GetFeaturePosition(featureID)
				geoSpots[#geoSpots + 1] = { x = x, z = z }
			end
		end
	end
	return geoSpots
end

---@return { x: number, z: number, worth: number }[]
local function getMetalSpots()
	local spots = {}
	for i, spot in ipairs(WG.metalSpots or {}) do
		spots[i] = { x = spot.x, z = spot.z, worth = spot.metal }
	end
	return spots
end

---Zero-K takes an extractor only on the very middle of a spot.
---@param spot { x: number, z: number, worth: number? }
---@param unitDefID UnitDefID
---@param facing integer
---@return { x: number, z: number }[]
local function getBuildingPositions(spot, unitDefID, facing)
	if spot.worth then
		return { { x = spot.x, z = spot.z } }
	end
	local x, _, z = Spring.Pos2BuildPos(unitDefID, spot.x, Spring.GetGroundHeight(spot.x, spot.z), spot.z, facing)
	return { { x = x, z = z } }
end

function UiFacts.GetSpotFinder()
	if WG.metalSpots == nil then
		return nil
	end
	return {
		isMetalMap = WG.metalSpots == false,
		allMetalSpots = getMetalSpots(),
		allGeoSpots = getGeoSpots(),
		GetBuildingPositions = getBuildingPositions,
	}
end

function UiFacts.GetUnitText(unitDefID)
	local unitDef = UnitDefs[unitDefID]
	return Spring.Utilities.GetHumanName(unitDef), Spring.Utilities.GetDescription(unitDef)
end

return UiFacts
