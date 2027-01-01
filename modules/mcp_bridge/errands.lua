-- Orders that carry a wish for as long as a unit has them: to go there together, or to go through with it. The engine
-- keeps no such thing with an order, so this looks for the order in the unit's queue to tell whether it still counts.

local GRACE_FRAMES = Game.gameSpeed -- in which an order is on its way to the simulation
local MAX_DEPTH = 20 -- orders in a queue that are looked through
local SAME_PLACE = 1 -- elmos; the engine rounds

---@class McpErrand
---@field legs { commandID: integer, params: number[] }[]
---@field givenFrame integer
---@field isTogether boolean? its units go at the pace of the slowest
---@field isCommitted boolean? nothing calls its units off
---@field engagedFrame integer? when one of them last had an enemy in reach

---@class McpErrands
---@field private byUnitID table<UnitID, McpErrand[]>
local Errands = {}
Errands.__index = Errands

---@return McpErrands
function Errands.new()
	return setmetatable({ byUnitID = {} }, Errands)
end

---For a saved game.
---@return table<UnitID, McpErrand[]>
function Errands:export()
	return self.byUnitID
end

---@param byUnitID table<UnitID, McpErrand[]>? from export
function Errands:import(byUnitID)
	self.byUnitID = byUnitID or {}
end

---The errand that all the units have as their last, to go on with.
---@private
---@param unitIDs UnitID[]
---@param isTogether boolean?
---@param isCommitted boolean?
---@return McpErrand?
function Errands:getShared(unitIDs, isTogether, isCommitted)
	local shared
	for i, unitID in ipairs(unitIDs) do
		local errands = self.byUnitID[unitID] or {}
		local last = errands[#errands]
		if not last or i > 1 and last ~= shared then
			return nil
		end
		shared = last
	end
	return shared and shared.isTogether == isTogether and shared.isCommitted == isCommitted and shared or nil
end

---To be called for every order that is given to units, also for those without a wish, which end the earlier ones.
---@param unitIDs UnitID[]
---@param order { commandID: integer?, params: number[]?, isQueued: boolean?, isTogether: boolean?, isCommitted: boolean? }
---@param frame integer
function Errands:add(unitIDs, order, frame)
	if not order.isQueued then
		for _, unitID in ipairs(unitIDs) do
			self.byUnitID[unitID] = nil
		end
	end
	local isTogether, isCommitted = order.isTogether or nil, order.isCommitted or nil
	if not isTogether and not isCommitted then
		return
	end
	local leg = { commandID = order.commandID, params = order.params }
	local shared = order.isQueued and self:getShared(unitIDs, isTogether, isCommitted)
	if shared then
		table.insert(shared.legs, leg)
		shared.givenFrame = frame
		return
	end
	local errand = { legs = { leg }, givenFrame = frame, isTogether = isTogether, isCommitted = isCommitted }
	for _, unitID in ipairs(unitIDs) do
		self.byUnitID[unitID] = self.byUnitID[unitID] or {}
		table.insert(self.byUnitID[unitID], errand)
	end
end

---@param errand McpErrand
---@param commandID integer
---@param x number or the ID of a target
---@param z number?
---@return boolean
local function hasLeg(errand, commandID, x, z)
	for _, leg in ipairs(errand.legs) do
		local params = leg.params
		if
			leg.commandID == commandID
			and math.abs(params[1] - x) <= SAME_PLACE
			and math.abs((params[3] or 0) - (z or 0)) <= SAME_PLACE
		then
			return true
		end
	end
	return false
end

---Whether the unit still has the order.
---@param unitID UnitID
---@param errand McpErrand
---@param frame integer
---@return boolean
local function isUnderWay(unitID, errand, frame)
	if frame - errand.givenFrame < GRACE_FRAMES then
		return true
	end
	for i = 1, MAX_DEPTH do
		local commandID, _, _, x, _, z = Spring.GetUnitCurrentCommand(unitID, i)
		if not commandID then
			return false
		elseif x and hasLeg(errand, commandID, x, z) then
			return true
		end
	end
	return false
end

---@param unitID UnitID
---@return boolean
function Errands:isCommitted(unitID)
	local frame = Spring.GetGameFrame()
	for _, errand in ipairs(self.byUnitID[unitID] or {}) do
		if errand.isCommitted and isUnderWay(unitID, errand, frame) then
			return true
		end
	end
	return false
end

---Forgets what is over. To be called once a second.
---@param isOwn fun(unitID: UnitID): boolean
---@param frame integer
---@return { errand: McpErrand, unitIDs: UnitID[] }[] marches of the units that go together
function Errands:refresh(isOwn, frame)
	local marches, byErrand = {}, {}
	for _, unitID in ipairs(table.sortedKeys(self.byUnitID)) do
		local errands = isOwn(unitID)
				and table.filterArray(self.byUnitID[unitID], function(errand)
					return isUnderWay(unitID, errand, frame)
				end)
			or {}
		self.byUnitID[unitID] = errands[1] and errands or nil
		local current = errands[1]
		if current and current.isTogether then
			if not byErrand[current] then
				byErrand[current] = { errand = current, unitIDs = {} }
				marches[#marches + 1] = byErrand[current]
			end
			table.insert(byErrand[current].unitIDs, unitID)
		end
	end
	return marches
end

return Errands
