local gadget = gadget ---@type Gadget

function gadget:GetInfo()
	return {
		name = "MCP APM",
		desc = "Adds the orders of MCP clients to their team's actions per minute",
		author = "Chris",
		date = "December 2026",
		license = "GNU GPL, v2 or later",
		layer = 100000000, -- after "APM Broadcast", whose figure this adds to
		enabled = true,
	}
end

-- The game leaves out what Lua code orders, and clients have no other way to give orders. As it does for a person, this
-- leaves out what goes on by itself: groups, scripts and idle turrets.

local ACTION = "mcpActionsPerMinute"

if gadgetHandler:IsSyncedCode() then
	local ActionCount = require("modules/mcp_bridge/action_count")
	local Teams = require("modules/mcp_bridge/teams")

	local FRAMES_PER_MINUTE = 60 * Game.gameSpeed
	local PERIOD, PHASE = 300, 1 -- as the game's own figure, which each of these goes with

	local startFrame = Spring.GetGameFrame() -- later than 0 in a loaded game, where the game too starts over
	local totals = {} ---@type table<TeamID, integer>

	function gadget:RecvLuaMsg(message, playerID)
		local teamID, count = ActionCount.Decode(message)
		if not teamID then
			return false
		end
		if Teams.MayPlay(playerID, teamID) and not select(3, Spring.GetTeamInfo(teamID, false)) then
			totals[teamID] = (totals[teamID] or 0) + count
		end
		return true
	end

	function gadget:GameFramePost(frame)
		if frame % PERIOD == PHASE and frame > startFrame then
			for teamID, total in pairs(totals) do
				SendToUnsynced(ACTION, teamID, total * FRAMES_PER_MINUTE / (frame - startFrame))
			end
		end
	end

	function gadget:TeamDied(teamID)
		-- the game's figure stays as it is from here on, and must not be added to again
		totals[teamID] = nil
	end
	return
end

function gadget:Initialize()
	gadgetHandler:AddSyncAction(ACTION, function(_, teamID, clientAPM)
		local teamAPM = GG.teamAPM -- the statistics read it
		if not teamAPM then
			return
		end
		local apm = math.floor((teamAPM[teamID] or 0) + clientAPM + 0.5)
		teamAPM[teamID] = apm
		if Script.LuaUI("ApmEvent") then
			Script.LuaUI.ApmEvent(teamID, apm)
		end
	end)
end

function gadget:Shutdown()
	gadgetHandler:RemoveSyncAction(ACTION)
end
