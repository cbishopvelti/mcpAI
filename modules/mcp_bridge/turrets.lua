-- Keeps construction turrets at work: they help to build, repair and reclaim what is in their reach. For a player, a
-- widget of the game does this, but only for the player's own team, so the turrets of an AI would stand idle.

local OrderMessage = require("modules/mcp_bridge/order_message")
local unitKinds = require("modules/mcp_bridge/unit_kinds")

local RESEND_FRAMES = 3 * Game.gameSpeed -- an order takes a moment to show up in the queue
local OFFSET = 50 -- elmos; the engine drops an order to fight to where the unit stands

local isTurret = {} ---@type table<UnitDefID, true>
local turretDefIDs = {} ---@type UnitDefID[]
for unitDefID, unitDef in pairs(UnitDefs) do
	if unitKinds.GetKind(unitDefID) == "builder" and (unitDef.speed or 0) == 0 then
		isTurret[unitDefID] = true
		turretDefIDs[#turretDefIDs + 1] = unitDefID
	end
end

local Turrets = {}

---Has the team's turrets without orders look for work. For unsynced code, as the team, about once a second.
---@param teamID TeamID
---@param sent table<UnitID, integer> the frame of the last order to each, which this keeps
---@param frame integer
function Turrets.Employ(teamID, sent, frame)
	for _, unitID in ipairs(Spring.GetTeamUnitsByDefs(teamID, turretDefIDs)) do
		local isFree = not Spring.GetUnitIsBeingBuilt(unitID) and Spring.GetUnitCommandCount(unitID) == 0
		if isFree and frame - (sent[unitID] or -RESEND_FRAMES) >= RESEND_FRAMES then
			sent[unitID] = frame
			local x, _, z = Spring.GetUnitPosition(unitID)
			x = x + (x > Game.mapSizeX / 2 and -OFFSET or OFFSET)
			z = z + (z > Game.mapSizeZ / 2 and -OFFSET or OFFSET)
			Spring.SendLuaRulesMsg(OrderMessage.Encode({
				teamID = teamID,
				unitIDs = { unitID },
				commandID = CMD.FIGHT,
				params = { x, Spring.GetGroundHeight(x, z), z },
				options = { "meta" }, -- reclaims enemies too
			}))
		end
	end
end

---Takes away the search for work, which never ends, so that an order put behind it has its turn. For synced code.
---@param unitID UnitID
function Turrets.MakeRoom(unitID)
	if isTurret[Spring.GetUnitDefID(unitID)] then
		local count = Spring.GetUnitCommandCount(unitID)
		local commandID, _, tag = Spring.GetUnitCurrentCommand(unitID, count)
		if count > 0 and commandID == CMD.FIGHT then
			Spring.GiveOrderToUnit(unitID, CMD.REMOVE, { tag }, 0)
		end
	end
end

return Turrets
