-- Notices when an army loses much of its value within one fight, so that the client can still save the rest. An army is a
-- group of the client, or armed units near each other that are in none.

local gameFacts = require("modules/mcp_bridge/game_facts")
local unitKinds = require("modules/mcp_bridge/unit_kinds")

local STEP = 0.25 -- of the value at the start of the fight; each further one is news again
local LEAST_VALUE = 400 -- metal of an army; a raider or two is not worth a wake
local CALM_FRAMES = 30 * Game.gameSpeed -- without a loss, after which the next one begins another fight
local ARMY_RADIUS = 1000 -- elmos, for units in no group
local MAX_UNIT_IDS = 60

---@class McpWatchedUnit
---@field name string
---@field value number metal, times what is left of its health
---@field group string?
---@field x number
---@field z number

---@class McpLosingFight
---@field group string?
---@field members table<UnitID, true>
---@field value number of all that took part, when they joined
---@field lost number
---@field told integer steps that the client knows of
---@field frame integer of the last loss
---@field x number of the last loss
---@field z number

---@class McpLossWatch
---@field private teamID TeamID
---@field private units table<UnitID, McpWatchedUnit> as of the last look
---@field private fights McpLosingFight[]
---@field private destroyed table<UnitID, true> since the last look
local LossWatch = {}
LossWatch.__index = LossWatch

---@param teamID TeamID
---@return McpLossWatch
function LossWatch.new(teamID)
	return setmetatable({ teamID = teamID, units = {}, fights = {}, destroyed = {} }, LossWatch)
end

---@param unitID UnitID that was lost, not reclaimed or given away
function LossWatch:onDestroyed(unitID)
	self.destroyed[unitID] = true
end

---@private
---@param getGroup fun(unitID: UnitID): string?
---@return table<UnitID, McpWatchedUnit>
function LossWatch:look(getGroup)
	local units = {}
	for _, unitID in ipairs(Spring.GetTeamUnits(self.teamID)) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		local unitDef = UnitDefs[unitDefID]
		if
			unitKinds.GetKind(unitDefID) == "combat"
			and (unitDef.speed or 0) > 0
			and unitKinds.GetSurfaceRange(unitDef) > 0
			and not gameFacts.IsCommander(unitDef)
			and not Spring.GetUnitIsDead(unitID)
			and not Spring.GetUnitIsBeingBuilt(unitID)
		then
			local health, maxHealth = Spring.GetUnitHealth(unitID)
			local x, _, z = Spring.GetUnitPosition(unitID)
			units[unitID] = {
				name = unitDef.name,
				value = (unitDef.metalCost or 0) * math.max(health, 0) / maxHealth,
				group = getGroup(unitID),
				x = x,
				z = z,
			}
		end
	end
	return units
end

---@param fight McpLosingFight
---@param unit McpWatchedUnit
---@return boolean
local function belongs(fight, unit)
	if fight.group or unit.group then
		return fight.group == unit.group
	end
	return math.distance2dSquared(fight.x, fight.z, unit.x, unit.z) <= ARMY_RADIUS * ARMY_RADIUS
end

---@param fight McpLosingFight
---@param units table<UnitID, McpWatchedUnit>
local function takeIn(fight, units)
	for unitID, unit in pairs(units) do
		if not fight.members[unitID] and belongs(fight, unit) then
			fight.members[unitID] = true
			fight.value = fight.value + unit.value
		end
	end
end

---@private
---@param unitID UnitID
---@param unit McpWatchedUnit as it was before
---@param frame integer
---@return McpLosingFight
function LossWatch:findFight(unitID, unit, frame)
	for _, fight in ipairs(self.fights) do
		if fight.group == unit.group and (fight.members[unitID] or belongs(fight, unit)) then
			return fight
		end
	end
	local fight =
		{ group = unit.group, members = {}, value = 0, lost = 0, told = 0, frame = frame, x = unit.x, z = unit.z }
	takeIn(fight, self.units)
	self.fights[#self.fights + 1] = fight
	return fight
end

---@param fight McpLosingFight
---@param units table<UnitID, McpWatchedUnit>
---@return table? event
---@return UnitID[]? unitIDs of those left
local function describe(fight, units)
	local steps = math.floor(fight.lost / fight.value / STEP + 1e-6)
	if fight.value < LEAST_VALUE or steps <= fight.told then
		return nil
	end
	fight.told = steps
	local left, unitIDs = {}, {}
	for _, unitID in ipairs(table.sortedKeys(fight.members)) do
		local unit = units[unitID]
		if unit then
			unitIDs[#unitIDs + 1] = unitID
			left[unit.name] = (left[unit.name] or 0) + 1
		end
	end
	return {
		event = "heavy_losses",
		group = fight.group,
		unit_ids = not fight.group and unitIDs[1] and #unitIDs <= MAX_UNIT_IDS and unitIDs or nil,
		x = math.floor(fight.x),
		z = math.floor(fight.z),
		lost = math.min(math.floor(fight.lost / fight.value * 100 + 0.5) / 100, 1),
		left = left,
	},
		unitIDs
end

---To be called as the team, about once a second.
---@param getGroup fun(unitID: UnitID): string? name of the unit's group
---@param assess fun(unitIDs: UnitID[], x: number, z: number): McpOdds
---@param frame integer
---@return table[] events
function LossWatch:check(getGroup, assess, frame)
	self.fights = table.filterArray(self.fights, function(fight)
		return frame - fight.frame <= CALM_FRAMES
	end)
	local units = self:look(getGroup)
	for _, unitID in ipairs(table.sortedKeys(self.units)) do
		local before, now = self.units[unitID], units[unitID]
		local loss = now and before.value - now.value or self.destroyed[unitID] and before.value or 0
		if loss > 0 then
			local fight = self:findFight(unitID, before, frame)
			fight.lost, fight.frame, fight.x, fight.z = fight.lost + loss, frame, before.x, before.z
		end
	end
	self.units, self.destroyed = units, {}

	local events = {}
	for _, fight in ipairs(self.fights) do
		local event, unitIDs = describe(fight, units)
		if event then
			local odds = assess(unitIDs --[[@as UnitID[] ]], fight.x, fight.z)
			event.advantage, event.enemies = odds.advantage, odds.enemies
			events[#events + 1] = event
		end
		takeIn(fight, units)
	end
	return events
end

return LossWatch
