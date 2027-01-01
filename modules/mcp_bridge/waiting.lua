-- Whether a unit is held by a `wait` order.

local Waiting = {}

---@param unitID UnitID
---@return boolean
function Waiting.IsWaiting(unitID)
	-- a factory keeps its wait in its build queue, and any other unit gives nil for that
	local queue = Spring.GetFactoryCommands(unitID, 1)
	if queue then
		return queue[1] ~= nil and queue[1].id == CMD.WAIT
	end
	return Spring.GetUnitCurrentCommand(unitID) == CMD.WAIT
end

return Waiting
