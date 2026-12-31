-- Where builders have buildings queued. Queueing a building that overlaps one already in the same queue
-- makes the engine cancel the queued one, so the LLM must not be led into it.

---@param unitDef UnitDef
---@param facing integer 1 and 3 turn the building sideways
---@return number width in elmos, along x
---@return number depth in elmos, along z
local function getFootprintSize(unitDef, facing)
	local width, depth = unitDef.xsize * Game.squareSize, unitDef.zsize * Game.squareSize
	if facing % 2 == 1 then
		return depth, width
	end
	return width, depth
end

local CONFIRM_SECONDS = 3 -- an order takes a moment to travel to the simulation and show up in the queue

---@class McpBuildSite
---@field defID UnitDefID
---@field x number
---@field z number
---@field facing integer
---@field builderID UnitID? whose queue it is in

-- both in GG because every file that includes this one gets its own copy
---@type table<UnitID, { site: McpBuildSite, expires: integer }[]>
local unconfirmed = table.ensureTable(GG, "mcpUnconfirmedBuildSites")

-- until which frame the unit's queue may still show what a later order replaced
---@type table<UnitID, integer>
local staleUntil = table.ensureTable(GG, "mcpStaleBuildQueues")

---@param unitID UnitID
---@param sites McpBuildSite[] receives the unit's sites
local function addSites(unitID, sites)
	local frame = Spring.GetGameFrame()
	local isStale = staleUntil[unitID] ~= nil and frame < staleUntil[unitID]
	for _, command in ipairs(not isStale and Spring.GetUnitCommands(unitID, -1) or {}) do
		local params = command.params
		if command.id < 0 and params[3] then
			sites[#sites + 1] =
				{ defID = -command.id, x = params[1], z = params[3], facing = params[4] or 0, builderID = unitID }
		end
	end
	for _, entry in ipairs(unconfirmed[unitID] or {}) do
		if frame < entry.expires then
			local site = entry.site
			sites[#sites + 1] = { defID = site.defID, x = site.x, z = site.z, facing = site.facing, builderID = unitID }
		end
	end
end

-- until which frame the unit may still be at the building that an order had it leave
---@type table<UnitID, integer>
local leavesUntil = table.ensureTable(GG, "mcpLeftBuildSites")

local BuildSites = {}

---@param unitIDs UnitID[]
---@return McpBuildSite[]
function BuildSites.GetQueued(unitIDs)
	local sites = {}
	for _, unitID in ipairs(unitIDs) do
		addSites(unitID, sites)
	end
	return sites
end

---@param sites McpBuildSite[]
---@param candidate McpBuildSite
---@return McpBuildSite? site the first one that the candidate overlaps
function BuildSites.FindOverlap(sites, candidate)
	local width, depth = getFootprintSize(UnitDefs[candidate.defID], candidate.facing)
	for _, site in ipairs(sites) do
		local siteWidth, siteDepth = getFootprintSize(UnitDefs[site.defID], site.facing)
		if
			math.abs(site.x - candidate.x) < (width + siteWidth) / 2
			and math.abs(site.z - candidate.z) < (depth + siteDepth) / 2
		then
			return site
		end
	end
end

---@param unitIDs UnitID[]
---@param site McpBuildSite
function BuildSites.Remember(unitIDs, site)
	local expires = Spring.GetGameFrame() + CONFIRM_SECONDS * Game.gameSpeed
	for _, unitID in ipairs(unitIDs) do
		local entries = table.ensureTable(unconfirmed, unitID)
		entries[#entries + 1] = { site = site, expires = expires }
	end
end

---For an order that replaces the queue.
---@param unitIDs UnitID[]
---@param isFinishing boolean? whether they first finish the building that they are at
function BuildSites.Forget(unitIDs, isFinishing)
	local expires = Spring.GetGameFrame() + CONFIRM_SECONDS * Game.gameSpeed
	for _, unitID in ipairs(unitIDs) do
		unconfirmed[unitID] = nil
		staleUntil[unitID] = expires
		leavesUntil[unitID] = not isFinishing and expires or nil
	end
end

---Whether the unit was just told to leave what it is building.
---@param unitID UnitID
---@return boolean
function BuildSites.IsLeaving(unitID)
	return Spring.GetGameFrame() < (leavesUntil[unitID] or 0)
end

return BuildSites
