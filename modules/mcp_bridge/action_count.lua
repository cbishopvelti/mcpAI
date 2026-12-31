-- How many orders a client gave, on their way from unsynced to synced code as a Lua message. That way a replay has them
-- too.

local PREFIX = "mcp_actions|"

local ActionCount = {}

---@param teamID TeamID
---@param count integer
function ActionCount.Send(teamID, count)
	Spring.SendLuaRulesMsg(PREFIX .. teamID .. "|" .. count)
end

---@param message string any player can send one
---@return TeamID? teamID nil when the message is something else, or malformed
---@return integer? count
function ActionCount.Decode(message)
	if message:sub(1, #PREFIX) ~= PREFIX then
		return nil
	end
	local teamID, count = message:match("^(%d+)|(%d%d?%d?)$", #PREFIX + 1)
	return tonumber(teamID), tonumber(count)
end

return ActionCount
