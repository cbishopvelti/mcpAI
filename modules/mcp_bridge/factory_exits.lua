-- Finds factories with a unit that does not get out, for example because a building stands in its way. Such a factory
-- builds nothing more, and the game does not say so.

local STUCK_SECONDS = 10

local radiusByDefID = {} ---@type table<UnitDefID, number> of the yard, in elmos
local factoryDefIDs = {} ---@type UnitDefID[]
local mayBlock = {} ---@type table<UnitDefID, boolean>
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitDef.isFactory then
		factoryDefIDs[#factoryDefIDs + 1] = unitDefID
		radiusByDefID[unitDefID] = math.min(unitDef.xsize, unitDef.zsize) * Game.squareSize / 2
	end
	mayBlock[unitDefID] = (unitDef.speed or 0) > 0 and not unitDef.canFly
end

---@class McpBlockedFactory
---@field factoryID UnitID
---@field blockerID UnitID

---@class McpFactoryExits
---@field private stays table<UnitID, { blockerID: UnitID, frame: integer, isReported: boolean }> by factory
local FactoryExits = {}
FactoryExits.__index = FactoryExits

---@return McpFactoryExits
function FactoryExits.new()
	return setmetatable({ stays = {} }, FactoryExits)
end

---@param factoryID UnitID
---@return UnitID?
local function findUnitInYard(factoryID)
	local x, _, z = Spring.GetUnitPosition(factoryID)
	local radius = radiusByDefID[Spring.GetUnitDefID(factoryID)]
	for _, unitID in ipairs(Spring.GetUnitsInCylinder(x, z, radius)) do
		if mayBlock[Spring.GetUnitDefID(unitID)] and not Spring.GetUnitIsBeingBuilt(unitID) then
			return unitID
		end
	end
end

---To be called about once a second, as the team.
---@param teamID TeamID
---@param frame integer
---@return McpBlockedFactory[] blocked each only once for every unit that is stuck
function FactoryExits:check(teamID, frame)
	local stays, blocked = {}, {}
	for _, factoryID in ipairs(Spring.GetTeamUnitsByDefs(teamID, factoryDefIDs)) do
		local blockerID = findUnitInYard(factoryID)
		if blockerID then
			local stay = self.stays[factoryID]
			if not stay or stay.blockerID ~= blockerID then
				stay = { blockerID = blockerID, frame = frame, isReported = false }
			end
			stays[factoryID] = stay
			if not stay.isReported and frame - stay.frame >= STUCK_SECONDS * Game.gameSpeed then
				stay.isReported = true
				blocked[#blocked + 1] = { factoryID = factoryID, blockerID = blockerID }
			end
		end
	end
	self.stays = stays
	return blocked
end

return FactoryExits
