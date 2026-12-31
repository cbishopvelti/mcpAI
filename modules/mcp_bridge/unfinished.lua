-- Buildings that builders have begun and not finished. An order that replaces a builder's queue leaves them to decay.

local BuildSites = require("modules/mcp_bridge/build_sites")

local Unfinished = {}

---@param unitID UnitID
---@return UnitID? siteID the building under construction, nil while the unit builds none. A factory's units are no buildings
function Unfinished.GetSite(unitID)
	local siteID = Spring.GetUnitIsBuilding(unitID)
	local unitDef = siteID and Spring.GetUnitIsBeingBuilt(siteID) and UnitDefs[Spring.GetUnitDefID(siteID)]
	return unitDef and (unitDef.speed or 0) == 0 and siteID or nil
end

---@param unitID UnitID
---@param isLeaving table<UnitID, true>
---@return boolean
local function isFollowing(unitID, isLeaving)
	for _, command in ipairs(Spring.GetUnitCommands(unitID, -1) or {}) do
		if command.id == CMD.GUARD and isLeaving[command.params[1]] then
			return true
		end
	end
	return false
end

---@param siteID UnitID
---@param stayingIDs UnitID[]
---@return boolean
local function isLookedAfter(siteID, stayingIDs)
	for _, unitID in ipairs(stayingIDs) do
		if Spring.GetUnitIsBuilding(unitID) == siteID then
			return true
		end
	end
	-- a builder that has yet to arrive goes on with what stands there
	local x, _, z = Spring.GetUnitPosition(siteID)
	local site = { defID = Spring.GetUnitDefID(siteID), x = x, z = z, facing = Spring.GetUnitBuildFacing(siteID) or 0 }
	local queued = BuildSites.FindOverlap(BuildSites.GetQueued(stayingIDs), site)
	return queued ~= nil and queued.defID == site.defID
end

---What nobody builds any more once these units have other orders.
---@param teamID TeamID
---@param unitIDs UnitID[]
---@param isKnown table<UnitID, true> sites to leave out. Gets those that are found
---@return { unit_id: UnitID, name: string, build_progress: number }[]? abandoned nil when there are none
function Unfinished.FindAbandoned(teamID, unitIDs, isKnown)
	local isLeaving, sites = {}, {}
	for _, unitID in ipairs(unitIDs) do
		isLeaving[unitID] = true
		local siteID = Unfinished.GetSite(unitID)
		if siteID and not isKnown[siteID] then
			isKnown[siteID] = true
			sites[#sites + 1] = siteID
		end
	end
	if not sites[1] then
		return nil
	end
	local stayingIDs = {}
	for _, unitID in ipairs(Spring.GetTeamUnits(teamID)) do
		local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
		if (unitDef.buildSpeed or 0) > 0 and not isLeaving[unitID] and not isFollowing(unitID, isLeaving) then
			stayingIDs[#stayingIDs + 1] = unitID
		end
	end
	local abandoned = {}
	for _, siteID in ipairs(sites) do
		if not isLookedAfter(siteID, stayingIDs) then
			local _, progress = Spring.GetUnitIsBeingBuilt(siteID)
			abandoned[#abandoned + 1] = {
				unit_id = siteID,
				name = UnitDefs[Spring.GetUnitDefID(siteID)].name,
				build_progress = math.floor((progress or 0) * 100) / 100,
			}
		end
	end
	return abandoned[1] and abandoned or nil
end

return Unfinished
