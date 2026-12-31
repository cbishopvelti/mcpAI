-- Whether a unit waits for orders in Zero-K.
local UnitIdleStates = {}

---@param unitID UnitID
---@param unitDefID UnitDefID
---@return boolean
function UnitIdleStates.IsIdle(unitID, unitDefID)
	if Spring.GetUnitIsBeingBuilt(unitID) then
		return false
	elseif UnitDefs[unitDefID].isFactory then
		return Spring.GetFactoryCommandCount(unitID) == 0
	end
	return Spring.GetUnitCommandCount(unitID) == 0
end

return UnitIdleStates
