---@param params table
---@return table? result
---@return string? err
local function setGameSpeed(params)
	local speed, paused = params.speed, params.paused
	if speed ~= nil and (type(speed) ~= "number" or speed < 0.1 or speed > 20) then
		return nil, "speed must be a number from 0.1 to 20"
	end
	if paused ~= nil and type(paused) ~= "boolean" then
		return nil, "paused must be true or false"
	end
	if speed then
		Spring.SendCommands("setspeed " .. speed)
	end
	if paused ~= nil then
		Spring.SendCommands("pause " .. (paused and 1 or 0))
	end
	return { requested = { speed = speed, paused = paused } }
end

return { Set = setGameSpeed }
