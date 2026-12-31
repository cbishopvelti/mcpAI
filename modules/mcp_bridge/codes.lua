-- The short codes that the lobby gives to the teams that a client may play. A client that joins with one has it as its
-- `client_key`, so that the lobby and the match know it by the code alone.

local LENGTH = 4 -- shorter than any key that a client makes for itself

local Codes = {}

---@param isTaken table<string, any> by code
---@return string code
function Codes.New(isTaken)
	local code
	repeat
		code = tostring(math.random(10 ^ (LENGTH - 1), 10 ^ LENGTH - 1)) -- no zero in front, which could get lost
	until not isTaken[code]
	return code
end

---@param clientKey string?
---@return boolean
function Codes.IsCode(clientKey)
	return clientKey ~= nil and #clientKey == LENGTH and not clientKey:find("%D")
end

return Codes
