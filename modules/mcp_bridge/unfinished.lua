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
		local leaderID = command.id == CMD.GUARD and command.params[1]
		if leaderID and (isLeaving[leaderID] or BuildSites.IsLeaving(leaderID)) then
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
		if Spring.GetUnitIsBuilding(unitID) == siteID and not BuildSites.IsLeaving(unitID) then
			return true
		end
	end
	-- a builder that has yet to arrive goes on with what stands there
	local x, _, z = Spring.GetUnitPosition(siteID)
	local site = { defID = Spring.GetUnitDefID(siteID), x = x, z = z, facing = Spring.GetUnitBuildFacing(siteID) or 0 }
	local queued = BuildSites.FindOverlap(BuildSites.GetQueued(stayingIDs), site)
	return queued ~= nil and queued.defID == site.defID
end

---@param teamID TeamID
---@param isLeaving table<UnitID, true>
---@return UnitID[] stayingIDs builders that keep to what they do, though not those that follow one that leaves
local function getStaying(teamID, isLeaving)
	return table.filterArray(Spring.GetTeamUnits(teamID), function(unitID)
		local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
		return (unitDef.buildSpeed or 0) > 0 and not isLeaving[unitID] and not isFollowing(unitID, isLeaving)
	end)
end

---The nearest building of this type that the team has begun near there.
---@param teamID TeamID
---@param unitDefID UnitDefID
---@param area MCPArea
---@param canUse fun(siteID: UnitID): boolean
---@param leavingIDs UnitID[]? who is about to get other orders. With it, only what nobody else is at counts
---@return UnitID? siteID
function Unfinished.Find(teamID, unitDefID, area, canUse, leavingIDs)
	local isLeaving = leavingIDs and table.toSet(leavingIDs)
	local stayingIDs ---@type UnitID[]?
	local nearest, nearestDistance
	for _, unitID in ipairs(Spring.GetUnitsInCylinder(area.x, area.z, area.radius, teamID)) do
		if
			Spring.GetUnitDefID(unitID) == unitDefID
			and Spring.GetUnitIsBeingBuilt(unitID)
			and not Spring.GetUnitIsDead(unitID)
			and canUse(unitID)
		then
			local x, _, z = Spring.GetUnitPosition(unitID)
			local distance = math.distance2dSquared(x, z, area.x, area.z)
			if not nearest or distance < nearestDistance then
				stayingIDs = stayingIDs or (isLeaving and getStaying(teamID, isLeaving)) or {}
				if not isLookedAfter(unitID, stayingIDs) then
					nearest, nearestDistance = unitID, distance
				end
			end
		end
	end
	return nearest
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
	local stayingIDs = getStaying(teamID, isLeaving)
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
