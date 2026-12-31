-- What a saved game keeps of a client's groups, scripts and settings. The engine saves nothing of the unsynced half of the
-- gadget, where these live, but it does save rules params. So the unsynced half sends a copy, now and then, to the synced
-- half, which puts it in private rules params of the team.

local PREFIX = "mcp_keep|"
local PARAM = "mcp_kept_"
local PIECE_LENGTH = 30000 -- a Lua message holds less than 64 KiB

---@alias McpKeptPart "state"|"codes" the code of scripts is apart, because it is long and seldom changes

local KeptState = {}

---For unsynced code.
---@param teamID TeamID
---@param part McpKeptPart
---@param text string empty to keep nothing
function KeptState.Send(teamID, part, text)
	local count = math.max(1, math.ceil(#text / PIECE_LENGTH))
	for i = 1, count do
		local piece = text:sub((i - 1) * PIECE_LENGTH + 1, i * PIECE_LENGTH)
		Spring.SendLuaRulesMsg(PREFIX .. table.concat({ teamID, part, i, count, piece }, "|"))
	end
end

---@param teamID TeamID
---@param part McpKeptPart
---@return string?
function KeptState.Get(teamID, part)
	return Spring.GetTeamRulesParam(teamID, PARAM .. part) --[[@as string?]]
end

---For synced code. Puts the text in place only once all of it is there, since the game may be saved in between.
---@return fun(message: string, mayKeep: fun(teamID: TeamID): boolean): boolean receive returns whether the message was one of these
function KeptState.NewReceiver()
	local arriving = {} ---@type table<string, string[]>
	return function(message, mayKeep)
		if message:sub(1, #PREFIX) ~= PREFIX then
			return false
		end
		local teamID, part, index, count, first = message:match("^(%d+)|(%l+)|(%d+)|(%d+)|()", #PREFIX + 1)
		teamID, index, count = tonumber(teamID), tonumber(index), tonumber(count)
		if not teamID or (part ~= "state" and part ~= "codes") or not mayKeep(teamID) then
			return true
		end
		local key = teamID .. part
		if index == 1 then
			arriving[key] = {}
		end
		local pieces = arriving[key]
		if not pieces or index ~= #pieces + 1 then
			return true
		end
		pieces[index] = message:sub(first)
		if index == count then
			arriving[key] = nil
			local text = table.concat(pieces)
			Spring.SetTeamRulesParam(teamID, PARAM .. part, text ~= "" and text or nil, { private = true })
		end
		return true
	end
end

return KeptState
