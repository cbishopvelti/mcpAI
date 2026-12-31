local Construction = require("modules/mcp_bridge/standing_orders/construction")
local Reach = require("modules/mcp_bridge/reach")
local Troops = require("modules/mcp_bridge/standing_orders/troops")

local MAX_SITES = 200
local RETRY_FRAMES = 30 * Game.gameSpeed
local BLOCKED = 0 -- Spring.TestBuildOrder

-- A building that ends like this was given up on purpose, or made way for its upgrade.
local GIVEN_UP = {} ---@type table<integer, true>
for _, name in ipairs({ "Reclaimed", "SelfD", "KilledByLua" }) do
	local damageID = Game.envDamageTypes[name]
	if damageID then
		GIVEN_UP[damageID] = true
	end
end

---@class McpRebuildSite: McpConstructionSite
---@field retryFrame integer
---@field isReported boolean
---@field waitingFor string? why nobody rebuilds it

local Rebuild = {} ---@type McpStandingOrder

---@param sites McpRebuildSite[]
---@param unitID UnitID
---@return McpRebuildSite?
local function findSite(sites, unitID)
	for _, site in ipairs(sites) do
		if site.unitID == unitID then
			return site
		end
	end
end

function Rebuild.read(params, teamID, previous)
	local unitIDs = params.unit_ids
	if type(unitIDs) ~= "table" or #unitIDs == 0 then
		return nil, "unit_ids must be a list of at least one building"
	end
	local sites = {}
	table.append(sites, previous and previous.sites or {})
	for _, unitID in ipairs(unitIDs) do
		if type(unitID) ~= "number" or Spring.GetUnitTeam(unitID) ~= teamID or Spring.GetUnitIsDead(unitID) then
			return nil, string.format("%s is not one of your buildings", tostring(unitID))
		elseif Troops.GetType(unitID).isMobile then
			return nil, string.format("Unit %d (%s) is not a building", unitID, Troops.GetType(unitID).name)
		elseif not findSite(sites, unitID) then
			local site = { orderedFrame = 0, retryFrame = 0, isReported = false }
			Construction.Watch(site, unitID)
			sites[#sites + 1] = site
		end
	end
	if #sites > MAX_SITES then
		return nil, "A group rebuilds up to " .. MAX_SITES .. " buildings"
	end
	return { sites = sites }
end

function Rebuild.start() end

---@param troops McpTroops
---@param site McpRebuildSite
---@return boolean isStanding
local function checkBuilding(troops, site)
	if not site.unitID or Spring.GetUnitTeam(site.unitID) ~= troops.teamID or Spring.GetUnitIsDead(site.unitID) then
		site.unitID = Construction.FindBuilding(troops.teamID, site)
		if site.unitID then
			Construction.Watch(site, site.unitID)
		end
	end
	return site.unitID ~= nil and not Spring.GetUnitIsBeingBuilt(site.unitID)
end

---@param site McpRebuildSite
---@return boolean
local function isBlocked(site)
	if site.unitID then
		return false
	end
	local x, y, z = Spring.Pos2BuildPos(site.defID, site.x, Spring.GetGroundHeight(site.x, site.z), site.z, site.facing)
	return Spring.TestBuildOrder(site.defID, x, y, z, site.facing) == BLOCKED
end

function Rebuild.tick(troops, order)
	for _, site in ipairs(order.sites) do
		if checkBuilding(troops, site) then
			site.builderID, site.waitingFor, site.isReported = nil, nil, false
		elseif Construction.CheckBuilder(troops, site) == "idle" then
			site.retryFrame = troops.frame + RETRY_FRAMES
			site.waitingFor = "another try, because the builder gave up"
		elseif not site.builderID and troops.frame >= site.retryFrame then
			local isInBounds = Troops.IsInBounds(troops.orders, site.x, site.z)
			local builderIDs = isInBounds and Construction.GetFreeBuilders(troops, site.defID) or {}
			local builderID = Reach.GetNearestUnit(builderIDs, site.x, site.z)
			if not isInBounds then
				site.waitingFor = "the end of stay_within, because it stood outside"
			elseif not builderID then
				site.waitingFor = builderIDs[1] and "a builder that can get there" or "a free builder that can build it"
			elseif Construction.IsDangerous(troops.teamID, site.x, site.z) then
				site.waitingFor = "the enemies there to leave"
			elseif isBlocked(site) then
				site.waitingFor = "the place to be free"
			else
				site.waitingFor = nil
				Construction.Order(troops, site, builderID)
				if not site.isReported then
					site.isReported = true
					troops.report("rebuild", Troops.GetDefType(site.defID).name, site.x, site.z)
				end
			end
		end
	end
end

function Rebuild.stop() end

function Rebuild.isStandingBy()
	return true
end

function Rebuild.onDestroyed(troops, order, unitID, damageID)
	local site = findSite(order.sites, unitID)
	if not site then
		return
	end
	site.unitID = nil
	if not Spring.GetUnitIsBeingBuilt(unitID) then
		-- the builder was done with this one
		site.builderID, site.retryFrame, site.isReported = nil, 0, false
	end
	if not GIVEN_UP[damageID] then
		return
	end
	local upgradeID = Construction.FindBuilding(troops.teamID, site, unitID)
	if upgradeID then
		Construction.Watch(site, upgradeID)
		return
	end
	table.removeFirst(order.sites, site)
	if not order.sites[1] then
		troops.finish("rebuild", "The last of the buildings was removed on purpose")
	end
end

function Rebuild.describe(_, order)
	local missing = {}
	for _, site in ipairs(order.sites) do
		if not site.unitID or Spring.GetUnitIsBeingBuilt(site.unitID) then
			missing[#missing + 1] = {
				name = Troops.GetDefType(site.defID).name,
				x = math.floor(site.x),
				z = math.floor(site.z),
				waiting_for = not site.builderID and site.waitingFor or nil,
			}
		end
	end
	return { buildings = #order.sites, missing = missing }
end

return Rebuild
