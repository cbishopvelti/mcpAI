local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "MCP Game Hooks",
		desc = "Reaches the gadgets of the game that the MCP bridge needs, and names its AIs",
		author = "Chris",
		date = "December 2026",
		license = "GNU GPL, v2 or later",
		layer = 1000, -- after "AI namer", which gives every AI a name of its own
		enabled = true,
		handler = true, -- to find another gadget
	}
end

if not gadgetHandler:IsSyncedCode() then
	return false
end

local STOCKPILE_GADGET = "Stockpile control"
local AI_NAME = "AI over MCP"
local LOBBY_NAME = "^AI ?over ?MCP ?%(%d+%)$" -- the lobby adds a number, and may take out the spaces
local STEPS = { -- what one stockpile command adds, by its options
	{ 100, { shift = true, ctrl = true } },
	{ 20, { ctrl = true } },
	{ 5, { shift = true } },
	{ 1, {} },
}

---How many missiles the unit keeps now, which the game tells only on the button.
---@param unitID UnitID
---@return integer?
local function getStockpileTarget(unitID)
	local index = Spring.FindUnitCmdDesc(unitID, CMD.STOCKPILE)
	local description = index and Spring.GetUnitCmdDescs(unitID, index, index)[1]
	return description and tonumber(description.name:match("/(%d+)$"))
end

---The game changes the number only for a player who presses the button, so this presses it. The game keeps to its limits.
---@param unitID UnitID
---@param count integer
function GG.McpSetStockpileTarget(unitID, count)
	local stockpile = gadgetHandler:FindGadget(STOCKPILE_GADGET)
	local target = getStockpileTarget(unitID)
	if not stockpile or not target then
		return
	end
	local unitDefID, teamID = Spring.GetUnitDefID(unitID), Spring.GetUnitTeam(unitID)
	local missing = math.abs(count - target)
	for _, step in ipairs(STEPS) do
		local size, keys = step[1], step[2]
		local options = { shift = keys.shift, ctrl = keys.ctrl, right = count < target }
		while missing >= size do
			stockpile:AllowCommand(unitID, unitDefID, teamID, CMD.STOCKPILE, {}, options, 0, -1, false, false)
			missing = missing - size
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
