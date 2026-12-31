-- What the protocol calls the orders in a unit's queue.

local ORDER_NAMES = {
	[CMD.MOVE] = "move",
	[CMD.FIGHT] = "fight",
	[CMD.PATROL] = "patrol",
	[CMD.ATTACK] = "attack",
	[CMD.AREA_ATTACK] = "attack",
	[CMD.GUARD] = "guard",
	[CMD.LOAD_UNITS] = "load",
	[CMD.LOAD_ONTO] = "load",
	[CMD.CAPTURE] = "capture",
	[CMD.REPAIR] = "repair",
	[CMD.RECLAIM] = "reclaim",
	[CMD.RESURRECT] = "resurrect",
	[CMD.UNLOAD_UNITS] = "unload",
	[CMD.UNLOAD_UNIT] = "unload",
	[CMD.MANUALFIRE] = "dgun",
	[CMD.STOP] = "stop",
	[CMD.WAIT] = "wait",
	[CMD.SELFD] = "self_destruct",
}

-- Not every game has all of these.
for name, orderName in pairs({
	RAW_MOVE = "move",
	RAW_BUILD = "move",
	AREA_ATTACK_GROUND = "attack",
	TRANSPORT_AREA_LOAD = "load",
	TRANSPORT_LOAD_UNIT = "load",
	EXTENDED_LOAD = "load",
	EXTENDED_UNLOAD = "unload",
}) do
	if GameCMD[name] then
		ORDER_NAMES[GameCMD[name]] = orderName
	end
end

---@param commandID integer
---@param isFactoryQueue boolean
---@return string
local function getOrderName(commandID, isFactoryQueue)
	if commandID < 0 then
		return isFactoryQueue and "produce" or "build"
	end
	return ORDER_NAMES[commandID] or tostring(CMD[commandID] or GameCMD[commandID] or commandID):lower()
end

---@param unitID UnitID
---@param isFactory boolean
---@return string? order
local function getCurrentOrder(unitID, isFactory)
	if isFactory then
		local queue = Spring.GetFactoryCommands(unitID, 1)
		return queue and queue[1] and getOrderName(queue[1].id, true)
	end
	local commandID = Spring.GetUnitCurrentCommand(unitID)
	return commandID and getOrderName(commandID, false)
end

return { Get = getOrderName, GetCurrent = getCurrentOrder }
