-- Zero-K uses the fire states of the engine as they are.
local FireStates = {
	HOLD_FIRE = 0,
	RETURN_FIRE = 1,
	FIRE_AT_WILL = 2,
	FIRE_AT_ALL = 3,
	DEFEND = -1, -- does not exist here
}

---@param unitID UnitID
---@return integer?
function FireStates.getUnitUserFirestate(unitID)
	return (Spring.GetUnitStates(unitID, false))
end

return FireStates
