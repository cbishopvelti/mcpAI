-- Finds something to do for units that have finished their orders, until the client has thought of the next: builders help
-- a factory or another builder, and armed units answer an attack nearby. What they do of their own accord is marked, so
-- that they still count as idle, and any order of the client replaces it. Also tells when armed units have nothing to do.

local EnemyMemory = require("modules/mcp_bridge/enemy_memory")
local OrderMessage = require("modules/mcp_bridge/order_message")
local Troops = require("modules/mcp_bridge/standing_orders/troops")
local unitIdleStates = require("modules/unit_idle_states")
local unitKinds = require("modules/mcp_bridge/unit_kinds")

local GAME_SPEED = Game.gameSpeed
local MARK = "meta" -- no order of a client has it, and it changes nothing about those given here
local HOLD_POSITION = 0

local HELP_AFTER_FRAMES = 3 * GAME_SPEED -- the client often gives the next order at once
local HELP_RADIUS = 1500 -- elmos

local ANSWER_RADIUS = 1500 -- elmos, from where a unit stands to the hit and to who did it
local HIT_FRAMES = 5 * GAME_SPEED -- a hit is answered for this long
local SAME_FIGHT_RADIUS = 500 -- elmos
local RESEND_FRAMES = 3 * GAME_SPEED
local CALM_FRAMES = 10 * GAME_SPEED -- since the last answer, after which a unit goes back
local BACK_RADIUS = 400 -- elmos
local LEASH = 1500 -- elmos from where it stood; an enemy that retreats draws it no further
local STRENGTH_RADIUS = 800 -- elmos
local MAX_ODDS = 1.5 -- enemy metal to that of those who would answer
local UNKNOWN_METAL = 100 -- of a moving dot on radar

local TELL_AFTER_FRAMES = 4 * GAME_SPEED -- so that those who arrive together are told together
local NEW_FRAMES = 45 * GAME_SPEED -- a unit this young waits for others
local NEW_COUNT = 4 -- as many of those are told without waiting
local CLUSTER_RADIUS = 800 -- elmos

---@class McpIdleUnit
---@field sinceFrame integer
---@field x number where the client left it
---@field z number
---@field isTold boolean?
---@field restsUntil integer? frame until which it answers nothing, after it was drawn too far
---@field sentFrame integer? when it last was told to answer, and has not gone back since

---@class McpHit
---@field x number of the unit that was hit
---@field z number
---@field enemyX number
---@field enemyZ number
---@field frame integer

---@class McpIdleUnits
---@field private teamID TeamID
---@field private armed table<UnitID, McpIdleUnit>
---@field private firstSeen table<UnitID, integer>
---@field private builders table<UnitID, integer> frame since which each has been without orders
---@field private hits McpHit[]
local IdleUnits = {}
IdleUnits.__index = IdleUnits

local armedDefIDs, builderDefIDs = {}, {} ---@type UnitDefID[], UnitDefID[]
for unitDefID, unitDef in pairs(UnitDefs) do
	if (unitDef.speed or 0) > 0 then
		local kind = unitKinds.GetKind(unitDefID)
		if kind == "builder" and unitDef.canAssist then
			builderDefIDs[#builderDefIDs + 1] = unitDefID
		elseif kind == "combat" and (unitDef.maxWeaponRange or 0) > 0 then
			armedDefIDs[#armedDefIDs + 1] = unitDefID
		end
	end
end

---Artillery and many others hold their position from the start, which says nothing of what the client wants.
---@param unitID UnitID
---@return boolean
local function isToldToHold(unitID)
	return Spring.GetUnitStates(unitID).movestate == HOLD_POSITION
		and UnitDefs[Spring.GetUnitDefID(unitID)].moveState ~= HOLD_POSITION
end

---@param teamID TeamID
---@return McpIdleUnits
function IdleUnits.new(teamID)
	return setmetatable({ teamID = teamID, armed = {}, firstSeen = {}, builders = {}, hits = {} }, IdleUnits)
end

---What the unit does of its own accord: an order given here, and what the game puts in front of it, such as to attack
---who it meets or to build what a guarded factory makes. Those in front often have no mark, and a client's order replaces
---all of these, so the last one tells whose they are.
---@param unitID UnitID
---@return integer[]? tags of all its orders; nil when it has none, or a client's
local function getOwnTags(unitID)
	local count = Spring.GetUnitCommandCount(unitID)
	local _, lastOptions = Spring.GetUnitCurrentCommand(unitID, count)
	if
		count == 0
		or not lastOptions
		or math.bit_and(lastOptions, CMD.OPT_META) + math.bit_and(lastOptions, CMD.OPT_INTERNAL) == 0
	then
		return nil
	end
	local tags = {}
	for i = 1, count do
		local _, _, tag = Spring.GetUnitCurrentCommand(unitID, i)
		tags[i] = tag
	end
	return tags
end

---Whether the unit waits for the client, also while it does something of its own accord.
---@param unitID UnitID
---@param unitDefID UnitDefID
---@return boolean
function IdleUnits.IsFree(unitID, unitDefID)
	if unitIdleStates.IsIdle(unitID, unitDefID) then
		return true
	end
	local unitDef = UnitDefs[unitDefID]
	-- turrets search for work with a marked order too, which is no idling
	return not unitDef.isFactory
		and (unitDef.speed or 0) > 0
		and not Spring.GetUnitIsBeingBuilt(unitID)
		and getOwnTags(unitID) ~= nil
end

---Takes away what the unit does of its own accord, so that an order put behind it has its turn. For synced code.
---@param unitID UnitID
function IdleUnits.MakeRoom(unitID)
	local tags = getOwnTags(unitID)
	if tags then
		Spring.GiveOrderToUnit(unitID, CMD.REMOVE, tags, 0)
	end
end

---@private
---@param unitIDs UnitID[]
---@param commandID integer
---@param params number[]
function IdleUnits:send(unitIDs, commandID, params)
	if unitIDs[1] then
		Spring.SendLuaRulesMsg(OrderMessage.Encode({
			teamID = self.teamID,
			unitIDs = unitIDs,
			commandID = commandID,
			params = params,
			options = { MARK },
		}))
	end
end

---@param unitID UnitID
---@param candidates UnitID[]
---@param mayGo fun(unitID: UnitID, x: number, z: number): boolean
---@return UnitID?
local function findNearestAtWork(unitID, candidates, mayGo)
	local x, _, z = Spring.GetUnitPosition(unitID)
	local atWork = table.filterArray(candidates, function(candidateID)
		if candidateID == unitID or not Spring.GetUnitIsBuilding(candidateID) then
			return false
		end
		local candidateX, _, candidateZ = Spring.GetUnitPosition(candidateID)
		return mayGo(unitID, candidateX, candidateZ)
	end)
	local nearestID, distance = Troops.GetNearest(atWork, x, z)
	return nearestID and distance <= HELP_RADIUS and nearestID or nil
end

---Has builders without orders help the nearest factory at work, or else the nearest builder. For unsynced code, as the
---team, about once a second.
---@param isStandingBy fun(unitID: UnitID): boolean
---@param mayGo fun(unitID: UnitID, x: number, z: number): boolean
---@param frame integer
function IdleUnits:employBuilders(isStandingBy, mayGo, frame)
	local since = {}
	local builderIDs = Spring.GetTeamUnitsByDefs(self.teamID, builderDefIDs)
	local factoryIDs ---@type UnitID[]?
	for _, unitID in ipairs(builderIDs) do
		local isIdle = unitIdleStates.IsIdle(unitID, Spring.GetUnitDefID(unitID))
		if isIdle and not isStandingBy(unitID) then
			since[unitID] = self.builders[unitID] or frame
			if frame - since[unitID] >= HELP_AFTER_FRAMES then
				factoryIDs = factoryIDs
					or table.filterArray(Spring.GetTeamUnits(self.teamID), function(otherID)
						return UnitDefs[Spring.GetUnitDefID(otherID)].isFactory
					end)
				local targetID = findNearestAtWork(unitID, factoryIDs, mayGo)
					or findNearestAtWork(unitID, builderIDs, mayGo)
				if targetID then
					self:send({ unitID }, CMD.GUARD, { targetID })
					since[unitID] = frame -- an order takes a moment to show up in the queue
				end
			end
		end
	end
	self.builders = since
end

---@private
---@param frame integer
function IdleUnits:forgetHits(frame)
	self.hits = table.filterArray(self.hits, function(hit)
		return frame - hit.frame < HIT_FRAMES
	end)
end

---@param unitID UnitID
---@param attackerID UnitID? nil when it is gone
---@param frame integer
function IdleUnits:onHit(unitID, attackerID, frame)
	local attackerDefID, enemyX, enemyZ, _ ---@type UnitDefID?, number?, number?, number?
	if attackerID then
		attackerDefID = Spring.GetUnitDefID(attackerID)
		enemyX, _, enemyZ = Spring.GetUnitPosition(attackerID)
	end
	local attackerType = attackerDefID and Troops.GetDefType(attackerDefID)
	if attackerType and (not attackerType.isMobile or attackerType.canFly) then
		return -- not worth walking into its guns, or out of reach
	elseif attackerID and not enemyX and EnemyMemory.Get(self.teamID, attackerID) then
		return -- a building too
	end
	local x, _, z = Spring.GetUnitPosition(unitID)
	if not enemyX then
		enemyX, enemyZ = x, z -- out of sight; many weapons reach further than their target sees
	end
	for _, hit in ipairs(self.hits) do
		if math.distance2dSquared(hit.enemyX, hit.enemyZ, enemyX, enemyZ) <= SAME_FIGHT_RADIUS * SAME_FIGHT_RADIUS then
			hit.x, hit.z, hit.enemyX, hit.enemyZ, hit.frame = x, z, enemyX, enemyZ, frame
			return
		end
	end
	self:forgetHits(frame)
	self.hits[#self.hits + 1] = { x = x, z = z, enemyX = enemyX, enemyZ = enemyZ, frame = frame }
end

---@private
---Those without orders. Forgets the others, so that they begin anew when they are done.
---@param isStandingBy fun(unitID: UnitID): boolean
---@param frame integer
---@return UnitID[] unitIDs
function IdleUnits:findArmed(isStandingBy, frame)
	local armed, firstSeen, unitIDs = {}, {}, {}
	for _, unitID in ipairs(Spring.GetTeamUnitsByDefs(self.teamID, armedDefIDs)) do
		if not Spring.GetUnitIsBeingBuilt(unitID) then
			firstSeen[unitID] = self.firstSeen[unitID] or frame
			if IdleUnits.IsFree(unitID, Spring.GetUnitDefID(unitID)) and not isStandingBy(unitID) then
				local x, _, z = Spring.GetUnitPosition(unitID)
				armed[unitID] = self.armed[unitID] or { sinceFrame = frame, x = x, z = z }
				unitIDs[#unitIDs + 1] = unitID
			end
		end
	end
	self.armed, self.firstSeen = armed, firstSeen
	return unitIDs
end

---@param x number
---@param z number
---@param otherX number
---@param otherZ number
---@param radius number
---@return boolean
local function isNear(x, z, otherX, otherZ, radius)
	return math.distance2dSquared(x, z, otherX, otherZ) <= radius * radius
end

---@param unitIDs UnitID[]
---@return number metal
local function getMetal(unitIDs)
	local metal = 0
	for _, unitID in ipairs(unitIDs) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		local unitDef = unitDefID and UnitDefs[unitDefID]
		if not unitDef then
			metal = metal + UNKNOWN_METAL
		elseif (unitDef.maxWeaponRange or 0) > 0 then
			metal = metal + (unitDef.metalCost or 0)
		end
	end
	return metal
end

---@private
---@param unitIDs UnitID[]
---@param mayGo fun(unitID: UnitID, x: number, z: number): boolean
---@param frame integer
function IdleUnits:answerHits(unitIDs, mayGo, frame)
	self:forgetHits(frame)
	for _, unitID in ipairs(unitIDs) do
		local unit = self.armed[unitID]
		if unit.sentFrame and Troops.GetDistance(unitID, unit.x, unit.z) > LEASH then
			unit.sentFrame, unit.restsUntil = nil, frame + CALM_FRAMES
			self:send({ unitID }, CMD.MOVE, Troops.ToPosition(unit.x, unit.z))
		end
	end
	for _, hit in ipairs(self.hits) do
		local able = table.filterArray(unitIDs, function(unitID)
			local unit = self.armed[unitID]
			return not Troops.GetType(unitID).canFly
				and (unit.restsUntil or 0) <= frame
				and isNear(unit.x, unit.z, hit.x, hit.z, ANSWER_RADIUS)
				and isNear(unit.x, unit.z, hit.enemyX, hit.enemyZ, ANSWER_RADIUS)
				and not isToldToHold(unitID)
				and mayGo(unitID, hit.enemyX, hit.enemyZ)
		end)
		local enemyIDs = Troops.GetEnemies(self.teamID, hit.enemyX, hit.enemyZ, STRENGTH_RADIUS)
		if able[1] and getMetal(enemyIDs) <= MAX_ODDS * getMetal(able) then
			local called = table.filterArray(able, function(unitID)
				local sentFrame = self.armed[unitID].sentFrame
				return not sentFrame or frame - sentFrame >= RESEND_FRAMES
			end)
			for _, unitID in ipairs(called) do
				self.armed[unitID].sentFrame = frame
			end
			self:send(called, CMD.FIGHT, Troops.ToPosition(hit.enemyX, hit.enemyZ))
		end
	end
	for _, unitID in ipairs(unitIDs) do
		local unit = self.armed[unitID]
		if unit.sentFrame and frame - unit.sentFrame >= CALM_FRAMES then
			unit.sentFrame = nil
			if Troops.GetDistance(unitID, unit.x, unit.z) > BACK_RADIUS then
				self:send({ unitID }, CMD.FIGHT, Troops.ToPosition(unit.x, unit.z))
			end
		end
	end
end

---@private
---@param unitIDs UnitID[]
---@param frame integer
---@param tell fun(unitID: UnitID)
function IdleUnits:tellIdle(unitIDs, frame, tell)
	local untold = table.filterArray(unitIDs, function(unitID)
		local unit = self.armed[unitID]
		return not unit.isTold and not unit.sentFrame
	end)
	for _, unitID in ipairs(untold) do
		local unit = self.armed[unitID]
		if not unit.isTold and frame - unit.sinceFrame >= TELL_AFTER_FRAMES then
			local cluster = table.filterArray(untold, function(otherID)
				local other = self.armed[otherID]
				return not other.isTold and isNear(unit.x, unit.z, other.x, other.z, CLUSTER_RADIUS)
			end)
			if frame - self.firstSeen[unitID] >= NEW_FRAMES or #cluster >= NEW_COUNT then
				for _, otherID in ipairs(cluster) do
					self.armed[otherID].isTold = true
					tell(otherID)
				end
			end
		end
	end
end

---Has armed units without orders fight those who attack near them, and go back. For unsynced code, as the team, about
---once a second.
---@param isStandingBy fun(unitID: UnitID): boolean
---@param mayGo fun(unitID: UnitID, x: number, z: number): boolean
---@param frame integer
---@param tell fun(unitID: UnitID) called once for each unit that has nothing to do
function IdleUnits:employArmed(isStandingBy, mayGo, frame, tell)
	local unitIDs = self:findArmed(isStandingBy, frame)
	self:answerHits(unitIDs, mayGo, frame)
	self:tellIdle(unitIDs, frame, tell)
end

return IdleUnits
