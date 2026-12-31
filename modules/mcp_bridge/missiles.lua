-- Weapons whose shots are built one by one and kept, such as nukes, EMP missiles and what stops them. The game keeps
-- building them up to the number wanted. Queries here run as the team, so they tell only what it may see.

local enemyMemory = require("modules/mcp_bridge/enemy_memory")
local gameFacts = require("modules/mcp_bridge/game_facts")

---@class McpMissile
---@field weaponDefID WeaponDefID
---@field limit integer
---@field launchWith "attack"|"dgun"|nil the order that launches it; nil for one that needs none
---@field isNuke boolean anti-nukes can stop it
---@field cover number? for an anti-nuke, how far from it a target may be for it to stop the missile

local DEFAULT_LIMIT = 99 -- as in unit_stockpile_limit.lua

---@param unitDef UnitDef
---@return McpMissile?
local function readMissile(unitDef)
	for _, weapon in ipairs(unitDef.weapons or {}) do
		local weaponDef = WeaponDefs[weapon.weaponDef]
		-- drones are kept in the same way, but nobody launches them
		if weaponDef.stockpile and not weaponDef.customParams.carried_unit then
			local isInterceptor = (tonumber(weaponDef.interceptor) or 0) > 0
			return {
				weaponDefID = weapon.weaponDef,
				limit = tonumber(weaponDef.customParams.stockpilelimit) or DEFAULT_LIMIT,
				launchWith = weaponDef.manualFire and (unitDef.canManualFire and "dgun" or "attack") or nil,
				isNuke = weaponDef.targetable == 1,
				cover = isInterceptor and gameFacts.GetCover(weaponDef) or nil,
			}
		end
	end
end

---How far from the unit a target may be for it to stop a nuke. In some games it needs no stock for that.
---@param unitDef UnitDef
---@return number?
local function readCover(unitDef)
	for _, weapon in ipairs(unitDef.weapons or {}) do
		local weaponDef = WeaponDefs[weapon.weaponDef]
		if (tonumber(weaponDef.interceptor) or 0) > 0 then
			return gameFacts.GetCover(weaponDef)
		end
	end
end

local missiles = {} ---@type table<UnitDefID, McpMissile>
local covers = {} ---@type table<UnitDefID, number>
for unitDefID, unitDef in pairs(UnitDefs) do
	missiles[unitDefID] = readMissile(unitDef)
	covers[unitDefID] = readCover(unitDef)
end

local Missiles = {}

---@param unitDefID UnitDefID?
---@return McpMissile?
function Missiles.Get(unitDefID)
	return missiles[unitDefID]
end

---@param value number
---@return number
local function toHundredths(value)
	return math.floor(value * 100 + 0.5) / 100
end

---@param unitID UnitID
---@return table? state nil for a unit without missiles, or one whose missiles the team may not see
function Missiles.GetState(unitID)
	local missile = missiles[Spring.GetUnitDefID(unitID)]
	if not missile then
		return nil
	end
	local ready, queued, progress = Spring.GetUnitStockpile(unitID)
	if not ready then
		return nil
	end
	return {
		ready = ready,
		wanted = ready + queued,
		limit = missile.limit,
		progress = queued > 0 and toHundredths(progress or 0) or nil,
		launch_with = missile.launchWith,
	}
end

---@param unitDefID UnitDefID
---@return table?
function Missiles.DescribeType(unitDefID)
	local missile = missiles[unitDefID]
	if not missile then
		return covers[unitDefID] and { anti_nuke_range = covers[unitDefID] }
	end
	local metal, energy, seconds = gameFacts.GetMissileCost(UnitDefs[unitDefID], WeaponDefs[missile.weaponDefID])
	return {
		metal_cost = metal,
		energy_cost = energy,
		seconds = math.floor(seconds + 0.5),
		limit = missile.limit,
		launch_with = missile.launchWith,
		anti_nuke_range = missile.cover,
	}
end

---@param unitIDs UnitID[]
---@return table<string, integer>? ready by unit type, for launchers and anti-nukes; nil without any
function Missiles.CountReady(unitIDs)
	local counts
	for _, unitID in ipairs(unitIDs) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		local missile = missiles[unitDefID]
		if missile and (missile.launchWith or missile.cover) and not Spring.GetUnitIsBeingBuilt(unitID) then
			local name = UnitDefs[unitDefID].name
			counts = counts or {}
			counts[name] = (counts[name] or 0) + (Spring.GetUnitStockpile(unitID) or 0)
		end
	end
	return counts
end

---The enemy anti-nukes that would try to stop a missile aimed here, as far as the team has seen them.
---@param teamID TeamID
---@param x number
---@param z number
---@return table<string, integer>? counts by unit type, nil without any
function Missiles.FindCover(teamID, x, z)
	local counts
	local function add(unitDefID, unitX, unitZ)
		local cover = covers[unitDefID]
		if cover and unitX and math.distance2dSquared(x, z, unitX, unitZ) < cover * cover then
			local name = UnitDefs[unitDefID].name
			counts = counts or {}
			counts[name] = (counts[name] or 0) + 1
		end
	end
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		if not Spring.IsUnitAllied(unitID) then
			local unitX, _, unitZ = Spring.GetUnitPosition(unitID)
			add(Spring.GetUnitDefID(unitID), unitX, unitZ)
		end
	end
	for _, memory in ipairs(enemyMemory.GetUnseen(teamID)) do
		add(memory.defID, memory.x, memory.z)
	end
	return counts
end

return Missiles
