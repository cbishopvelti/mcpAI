-- What the standing orders share.

local GameFacts = require("modules/mcp_bridge/game_facts")

local GAME_SPEED = Game.gameSpeed
local RESEND_FRAMES = 10 * GAME_SPEED
-- Units take room, so a larger crowd counts as arrived further out.
local CROWD_RADIUS, CROWD_RADIUS_PER_ROOT = 200, 40 -- elmos
local WAY_IN = 0.8 -- of an area's radius, so that a unit that left does not go all the way to the middle

---@class McpUnitType
---@field name string
---@field isMobile boolean
---@field canFly boolean
---@field canReclaim boolean
---@field range number 0 when unarmed
---@field isFactory boolean
---@field extractsMetal boolean
---@field buildable table<UnitDefID, true>

---@class McpDirectOrder that a member carries out, before the group has it back
---@field isByPerson boolean
---@field idleFrame integer? since when the unit has nothing left to do

---@class McpEvasion a unit on the run from enemies
---@field sinceFrame integer
---@field dangerFrame integer when there last was danger
---@field stepFrame integer? when it was last sent
---@field place number[]? where it runs to
---@field hasCloaked boolean? whether it cloaked for this

---@class McpGroupMember
---@field unitID UnitID
---@field retreat "away"|"overruled"|nil overruled while it carries out a direct order that came after
---@field withdraw "away"|"overruled"|nil the same, while the whole group withdraws
---@field evade McpEvasion?
---@field health number? fraction that it had a second ago
---@field direct McpDirectOrder?
---@field isReleased boolean whether it went off to the attack that the group gathered for
---@field orderedFrame integer? when it last got a direct order
---@field heldBy UnitID? the gun that it was stopped in front of
---@field safeX number? where it last was out of reach of guns to avoid
---@field safeZ number?
---@field isAtHome boolean? false while it scouts
---@field home { x: number, z: number }? where it goes after scouting
---@field sentFrame integer? when it was last sent to where it waits
---@field turnedBackFrame integer? when it was last sent back into the area that it is to stay within
---@field quietUntil integer? frame until which that is not told again
---@field isInArea boolean? whether it has got to the area that it is to defend

---@class McpTroops what the standing orders need of a group and its team
---@field teamID TeamID
---@field frame integer
---@field members McpGroupMember[] finished and alive, by unit ID
---@field orders table<string, table> the group's standing orders by kind
---@field isTaken table<UnitID, true> builders that have got work in this turn
---@field enemies McpEnemyGroups
---@field command fun(unitIDs: UnitID[], commandID: integer, params: number[], options: string[]?)
---@field send fun(unitIDs: UnitID[], commandID: integer, params: number[], isTogether: boolean?, isCommitted: boolean?)
---@field isIdle fun(unitID: UnitID): boolean
---@field isCommitted fun(unitID: UnitID): boolean whether it carries out an order that nothing is to call it off from
---@field report fun(kind: string, unitName: string, x: number, z: number) that the standing order did something
---@field finish fun(kind: string, reason: string)
---@field tell fun(event: table) an event about the group
---@field findFront fun(unitIDs: UnitID[]): number?, number? where they fight or are about to
---@field assess fun(unitIDs: UnitID[], x: number, z: number, areAllThere: boolean?): McpOdds

---@class McpStandingOrder
---@field read fun(params: table, teamID: TeamID, previous: table?): table?, string?
---@field start fun(troops: McpTroops, order: table)
---@field tick fun(troops: McpTroops, order: table)
---@field stop fun(troops: McpTroops, order: table)
---@field describe fun(troops: McpTroops, order: table): table
---@field isStandingBy fun(member: McpGroupMember, order: table): boolean whether the unit is idle because this wants it so
---@field onDestroyed (fun(troops: McpTroops, order: table, unitID: UnitID, damageID: integer?))?

local unitTypes = {} ---@type table<UnitDefID, McpUnitType>

local Troops = {}

---@param unitDefID UnitDefID
---@return McpUnitType
function Troops.GetDefType(unitDefID)
	local unitType = unitTypes[unitDefID]
	if not unitType then
		local unitDef = UnitDefs[unitDefID]
		unitType = {
			name = unitDef.name,
			isMobile = (unitDef.speed or 0) > 0,
			canFly = unitDef.canFly or false,
			canReclaim = unitDef.canReclaim or false,
			range = unitDef.maxWeaponRange or 0,
			isFactory = unitDef.isFactory or false,
			extractsMetal = GameFacts.IsExtractor(unitDef),
			buildable = table.toSet(unitDef.buildOptions or {}),
		}
		unitTypes[unitDefID] = unitType
	end
	return unitType
end

---@param unitID UnitID
---@return McpUnitType
function Troops.GetType(unitID)
	return Troops.GetDefType(Spring.GetUnitDefID(unitID))
end

---@param params table
---@param xKey string?
---@param zKey string?
---@return number? x
---@return number|string zOrErr
function Troops.ReadPoint(params, xKey, zKey)
	xKey, zKey = xKey or "x", zKey or "z"
	local x, z = params[xKey], params[zKey]
	if type(x) ~= "number" or type(z) ~= "number" then
		return nil, string.format("%s and %s must be numbers", xKey, zKey)
	elseif x < 0 or z < 0 or x > Game.mapSizeX or z > Game.mapSizeZ then
		return nil,
			string.format("%s and %s are off the map, which is %d by %d", xKey, zKey, Game.mapSizeX, Game.mapSizeZ)
	end
	return x, z
end

---@param x number
---@param z number
---@return number[]
function Troops.ToPosition(x, z)
	return { x, Spring.GetGroundHeight(x, z), z }
end

---@param unitID UnitID
---@param x number
---@param z number
---@return number
function Troops.GetDistance(unitID, x, z)
	local unitX, _, unitZ = Spring.GetUnitPosition(unitID)
	return math.sqrt(math.distance2dSquared(unitX, unitZ, x, z))
end

---@param orders table<string, table> a group's standing orders
---@param x number
---@param z number
---@param margin number? how far outside it still counts
---@return boolean isInBounds whether the group may go there; true when it is not bound to an area
function Troops.IsInBounds(orders, x, z, margin)
	local bounds = orders.stay_within
	if not bounds then
		return true
	end
	local radius = bounds.radius + (margin or 0)
	return math.distance2dSquared(x, z, bounds.x, bounds.z) <= radius * radius
end

---@param orders table<string, table> a group's standing orders
---@param unitID UnitID
---@return boolean
function Troops.IsUnitInBounds(orders, unitID)
	local x, _, z = Spring.GetUnitPosition(unitID)
	return Troops.IsInBounds(orders, x, z)
end

---@param unitIDs UnitID[]
---@param x number
---@param z number
---@return UnitID?
---@return number? distance
function Troops.GetNearest(unitIDs, x, z)
	local nearest, nearestDistance
	for _, unitID in ipairs(unitIDs) do
		local distance = Troops.GetDistance(unitID, x, z)
		if not nearest or distance < nearestDistance then
			nearest, nearestDistance = unitID, distance
		end
	end
	return nearest, nearestDistance
end

---@param count integer
---@return number radius
function Troops.GetCrowdRadius(count)
	return CROWD_RADIUS + CROWD_RADIUS_PER_ROOT * math.sqrt(count)
end

---The team's enemies that it sees or has on radar.
---@param teamID TeamID
---@param x number
---@param z number
---@param radius number
---@return UnitID[]
function Troops.GetEnemies(teamID, x, z, radius)
	local gaiaTeamID = Spring.GetGaiaTeamID()
	return table.filterArray(Spring.GetUnitsInCylinder(x, z, radius), function(unitID)
		local unitTeamID = Spring.GetUnitTeam(unitID)
		return unitTeamID ~= nil and unitTeamID ~= gaiaTeamID and not Spring.AreTeamsAllied(unitTeamID, teamID)
	end)
end

---Ends the direct order of a member, which then does again what the group does.
---@param member McpGroupMember
function Troops.TakeBack(member)
	member.direct, member.heldBy = nil, nil
	if member.retreat ~= "away" and member.withdraw ~= "away" then
		member.sentFrame = nil
	end
	if member.retreat == "overruled" then
		member.retreat = "away"
	end
	if member.withdraw == "overruled" then
		member.withdraw = nil
	end
end

---Has all members take part again in what the group does.
---@param troops McpTroops
function Troops.CallTogether(troops)
	for _, member in ipairs(troops.members) do
		member.isReleased = false
		Troops.TakeBack(member)
	end
end

---The members that take part in what the group does.
---@param troops McpTroops
---@return McpGroupMember[]
function Troops.GetReady(troops)
	return table.filterArray(troops.members, function(member)
		return not member.isReleased
			and not member.direct
			and not member.retreat
			and not member.withdraw
			and not member.evade
			and Troops.GetType(member.unitID).isMobile
	end)
end

---Whether the unit has yet to be sent to the point, or has stopped short of it.
---@param troops McpTroops
---@param member McpGroupMember
---@param radius number
---@param x number
---@param z number
---@return boolean
function Troops.NeedsSending(troops, member, radius, x, z)
	if member.heldBy then
		return false
	elseif not member.sentFrame then
		return true
	end
	return troops.frame - member.sentFrame >= RESEND_FRAMES
		and troops.isIdle(member.unitID)
		and Troops.GetDistance(member.unitID, x, z) > radius
end

---Moves a member that has left an area to just inside it.
---@param troops McpTroops
---@param member McpGroupMember
---@param area { x: number, z: number, radius: number }
function Troops.TurnBack(troops, member, area)
	local x, _, z = Spring.GetUnitPosition(member.unitID)
	local scale = area.radius * WAY_IN / Troops.GetDistance(member.unitID, area.x, area.z)
	if member.turnedBackFrame and troops.isIdle(member.unitID) then
		scale = 0 -- it did not get to the nearest place, which may be a cliff
	end
	member.turnedBackFrame = troops.frame
	Troops.Send(troops, { member }, CMD.MOVE, area.x + (x - area.x) * scale, area.z + (z - area.z) * scale)
end

---@param troops McpTroops
---@param members McpGroupMember[]
---@param commandID integer
---@param x number
---@param z number
---@param isTogether boolean? they go at the pace of the slowest
---@param isCommitted boolean? nothing calls them off
function Troops.Send(troops, members, commandID, x, z, isTogether, isCommitted)
	if members[1] then
		local unitIDs = {}
		for i, member in ipairs(members) do
			member.sentFrame, member.heldBy = troops.frame, nil
			unitIDs[i] = member.unitID
		end
		troops.send(unitIDs, commandID, Troops.ToPosition(x, z), isTogether, isCommitted)
	end
end

return Troops
