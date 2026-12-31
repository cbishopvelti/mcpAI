if not gadgetHandler:IsSyncedCode() then
	return false
end

function gadget:GetInfo()
	return {
		name = "MCP Game Hooks",
		desc = "Sets how many missiles a unit keeps, and names the AIs over MCP",
		author = "Chris",
		date = "December 2026",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

local AI_NAME = "AI over MCP"
local LOBBY_NAME = "^AI ?over ?MCP ?%(%d+%)$" -- the lobby adds a number, and may take out the spaces

---Zero-K builds stocked missiles for as long as the unit has orders for them, one for each.
---@param unitID UnitID
---@param count integer
function GG.McpSetStockpileTarget(unitID, count)
	local ready, ordered = Spring.GetUnitStockpile(unitID)
	if ready then
		local missing = count - ready - ordered
		local options = missing < 0 and CMD.OPT_RIGHT or 0
		for _ = 1, math.abs(missing) do
			Spring.GiveOrderToUnit(unitID, CMD.STOCKPILE, {}, options)
		end
	end
end

function gadget:GameID()
	for _, teamID in ipairs(Spring.GetTeamList()) do
		local aiName = select(2, Spring.GetAIInfo(teamID))
		if type(aiName) == "string" and aiName:find(LOBBY_NAME) then
			Spring.SetGameRulesParam("ainame_" .. teamID, AI_NAME)
		end
	end
end
