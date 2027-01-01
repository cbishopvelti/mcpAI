-- Steers armed ground units and ships in a fight, several times a second, which is too often for the client. It only touches
-- units that carry out a `fight` order: they keep their distance from enemies of shorter range, shoot at the same enemy, pull
-- back when badly damaged, and give up on enemies that keep out of their reach. `move` and `attack` stay as they are.
-- What it does was measured in fights between equal armies in the engine: see README.md, "Units in a fight".

local OrderMessage = require("modules/mcp_bridge/order_message")
local unitKinds = require("modules/mcp_bridge/unit_kinds")

local GAME_SPEED = Game.gameSpeed
local MARK = "meta" -- as in idle_units.lua: no order of a client has it
local HOLD_POSITION, FIRE_AT_WILL = 0, 2

local PERIOD = 10 -- frames
local SIGHT, SIGHT_BEYOND_RANGE = 500, 200 -- elmos
local MAP_EDGE = 50 -- elmos

local OUTRANGES = 1.1 -- times the other's range
-- One that is much slower can't get away, and only turns its back.
local LEAST_PACE = 0.9 -- times the enemy's speed
local STEP_WITHIN, STEP_UNTIL = 0.85, 0.97 -- of its own range
local STEP_LENGTH = 120 -- elmos
local STEP_FRAMES = 20
local HURT = 0.35 -- of full health
local DANGER_MARGIN = 60 -- elmos beyond the range of an enemy

local KEEP_TARGET = 0.7 -- its score, so that units don't switch for little

local OUTRANGED_MARGIN = 150 -- elmos beyond the range of an enemy
local CHASE_FRAMES = 3 * GAME_SPEED
local CLOSING_IN = 25 -- elmos nearer to the enemy than it was on average lately
local AVERAGING, FORGETTING = 0.9, 0.93 -- per turn; about 5 seconds
local TOGETHER_RADIUS = 400 -- elmos
local WORST_TRADE = 1.5 -- metal lost to metal destroyed
local LEAST_LOSS = 0.05 -- of the units' metal, lately
local RALLY_RADIUS, RALLY_DISTANCE = 4000, 900 -- elmos
local AWAY_FRAMES = 15 * GAME_SPEED -- in which nothing sends them back
local TELL_FRAMES = 30 * GAME_SPEED

---@class McpFighterType
---@field range number against anything but aircraft, 0 when unarmed
---@field speed number 0 for buildings
---@field canFly boolean
---@field damagePerSecond number
---@field shot number damage of about one volley
---@field health number
---@field metal number
---@field isFighter boolean whether this file steers it
---@field isRefuge boolean
---@field holdsByDefault boolean

---@class McpFighter
---@field x number
---@field z number
---@field shot number as in McpFighterType
---@field targetID UnitID?
---@field steppedFrame integer?
---@field hasPulledBack boolean?
---@field lost number metal, lately
---@field destroyed number
---@field outranger McpOutranger? the nearest mobile enemy that reaches further
---@field sinceFrame integer? when there first was one
---@field gap number? average distance to it

---@class McpOutranger
---@field name string
---@field x number
---@field z number
---@field distance number

---@class McpSurroundings what a unit has around it
---@field inReach McpSeenEnemy[]
---@field awayX number direction away from armed enemies, the near ones counting most
---@field awayZ number
---@field nearest McpFighterType? the nearest armed enemy
---@field distance number to it
---@field isInDanger boolean
---@field outranger McpOutranger?

local types = {} ---@type table<UnitDefID, McpFighterType>

---@param unitDef UnitDef
---@return number
local function getShotDamage(unitDef)
	local most = 0
	for _, weapon in ipairs(unitDef.weapons) do
		local weaponDef = WeaponDefs[weapon.weaponDef]
		if unitKinds.IsGun(weaponDef) and not weaponDef.manualFire then
			local damage = weaponDef.damages[Game.armorTypes.default] or 0
			most = math.max(most, damage * (weaponDef.salvoSize or 1) * (weaponDef.projectiles or 1))
		end
	end
	return most
end

---@param unitDefID UnitDefID
---@return McpFighterType
local function getType(unitDefID)
	local unitType = types[unitDefID]
	if not unitType then
		local unitDef = UnitDefs[unitDefID]
		local damagePerSecond = unitKinds.GetDamageByTarget(unitDef)
		local range, speed = unitKinds.GetSurfaceRange(unitDef), unitDef.speed or 0
		local isCombat = unitKinds.GetKind(unitDefID) == "combat"
		unitType = {
			range = range,
			speed = speed,
			canFly = unitDef.canFly or false,
			damagePerSecond = damagePerSecond,
			shot = math.max(getShotDamage(unitDef), damagePerSecond / 2),
			health = unitDef.health,
			metal = unitDef.metalCost or 0,
			isFighter = isCombat and speed > 0 and not unitDef.canFly and range > 0,
			-- true for many, such as rocket bots and artillery, so then it says nothing about what the client wants
			holdsByDefault = unitDef.moveState == HOLD_POSITION,
			isRefuge = speed == 0 and (isCombat and range > 0 or unitDef.isFactory or false),
		}
		types[unitDefID] = unitType
	end
	return unitType
end

local fighterDefIDs = {} ---@type UnitDefID[]
for unitDefID in pairs(UnitDefs) do
	if getType(unitDefID).isFighter then
		fighterDefIDs[#fighterDefIDs + 1] = unitDefID
	end
end

---@class McpCombatMicro
---@field private teamID TeamID
---@field private tell fun(event: table)
---@field private fighters table<UnitID, McpFighter>
---@field private awayUntil table<UnitID, integer>
---@field private toldFrame integer?
local CombatMicro = {}
CombatMicro.__index = CombatMicro

---@param teamID TeamID
---@param tell fun(event: table)
---@return McpCombatMicro
function CombatMicro.new(teamID, tell)
	return setmetatable({ teamID = teamID, tell = tell, fighters = {}, awayUntil = {} }, CombatMicro)
end

---@private
---@param unitIDs UnitID[]
---@param commandID integer
---@param params number[]
---@param options string[]?
function CombatMicro:send(unitIDs, commandID, params, options)
	Spring.SendLuaRulesMsg(OrderMessage.Encode({
		teamID = self.teamID,
		unitIDs = unitIDs,
		commandID = commandID,
		params = params,
		options = options or {},
	}))
end

---The engine puts an attack in front of a `fight` that has met an enemy, with nothing to tell it from the client's own. But
---only a `fight` that has begun also holds where it began.
---@param unitID UnitID
---@return boolean isFighting
---@return integer? stepTag of the step that this file put in front
local function readQueue(unitID)
	local stepTag
	local hasAttack = false
	for i = 1, 3 do
		local commandID, options, tag, _, _, _, startX = Spring.GetUnitCurrentCommand(unitID, i)
		if commandID == CMD.FIGHT then
			return not hasAttack or startX ~= nil, stepTag
		elseif commandID == CMD.ATTACK then
			hasAttack = true
		elseif i == 1 and commandID == CMD.MOVE and math.bit_and(options, CMD.OPT_META) ~= 0 then
			stepTag = tag
		else
			return false
		end
	end
	return false
end

---@class McpSeenEnemy
---@field unitID UnitID
---@field unitType McpFighterType
---@field name string
---@field x number
---@field z number
---@field isArmed boolean

---@param unitID UnitID
---@param teamID TeamID
---@return McpSeenEnemy|false enemy false for anything else, such as a dot on radar or an aircraft
local function readEnemy(unitID, teamID)
	local unitTeamID = Spring.GetUnitTeam(unitID)
	if not unitTeamID or unitTeamID == Spring.GetGaiaTeamID() or Spring.AreTeamsAllied(unitTeamID, teamID) then
		return false
	end
	local unitDefID = Spring.GetUnitDefID(unitID)
	local unitType = unitDefID and getType(unitDefID)
	if not unitType or unitType.canFly then
		return false
	end
	local x, _, z = Spring.GetUnitPosition(unitID)
	return {
		unitID = unitID,
		unitType = unitType,
		name = UnitDefs[unitDefID].name,
		x = x,
		z = z,
		isArmed = unitType.range > 0 and not Spring.GetUnitIsBeingBuilt(unitID),
	}
end

---@param unitType McpFighterType
---@param x number
---@param z number
---@param teamID TeamID
---@param seen table<UnitID, McpSeenEnemy|false> what other units have found in this frame
---@return McpSurroundings
local function lookAround(unitType, x, z, teamID, seen)
	local around = { inReach = {}, awayX = 0, awayZ = 0, distance = math.huge, isInDanger = false }
	for _, unitID in ipairs(Spring.GetUnitsInCylinder(x, z, math.max(unitType.range, SIGHT) + SIGHT_BEYOND_RANGE)) do
		local enemy = seen[unitID]
		if enemy == nil then
			enemy = readEnemy(unitID, teamID)
			seen[unitID] = enemy
		end
		if enemy then
			local enemyType = enemy.unitType
			local distance = math.max(math.sqrt(math.distance2dSquared(x, z, enemy.x, enemy.z)), 1)
			if distance <= unitType.range then
				table.insert(around.inReach, enemy)
			end
			if enemy.isArmed then
				local weight = 1 / (distance * distance)
				around.awayX = around.awayX + (x - enemy.x) * weight
				around.awayZ = around.awayZ + (z - enemy.z) * weight
				if distance < around.distance then
					around.nearest, around.distance = enemyType, distance
				end
				around.isInDanger = around.isInDanger or distance < enemyType.range + DANGER_MARGIN
				local isOutranger = enemyType.speed > 0
					and enemyType.range > unitType.range * OUTRANGES
					and distance < enemyType.range + OUTRANGED_MARGIN
				if isOutranger and (not around.outranger or distance < around.outranger.distance) then
					around.outranger = { name = enemy.name, x = enemy.x, z = enemy.z, distance = distance }
				end
			end
		end
	end
	return around
end

---Picks what dies soonest for the damage it does, and leaves out what the others will kill anyway.
---@param fighter McpFighter
---@param unitType McpFighterType
---@param around McpSurroundings
---@param pledged table<UnitID, number> damage that the others are about to do
---@return UnitID?
local function pickTarget(fighter, unitType, around, pledged)
	local best, bestScore
	for _, enemy in ipairs(around.inReach) do
		local health = Spring.GetUnitHealth(enemy.unitID) or enemy.unitType.health
		local left = health - (pledged[enemy.unitID] or 0)
		local score = left > 0 and left / math.max(enemy.unitType.damagePerSecond, 1) or math.huge
		if enemy.unitID == fighter.targetID then
			score = score * KEEP_TARGET
		end
		if not best or score < bestScore then
			best, bestScore = enemy.unitID, score
		end
	end
	if best then
		pledged[best] = (pledged[best] or 0) + unitType.shot
	end
	return best
end

---@param unitID UnitID
---@param unitType McpFighterType
---@param fighter McpFighter
---@param around McpSurroundings
---@param isStepping boolean
---@return boolean
local function shouldStepBack(unitID, unitType, fighter, around, isStepping)
	local nearest = around.nearest
	if not nearest or unitType.speed < nearest.speed * LEAST_PACE then
		return false
	end
	local within = unitType.range * (isStepping and STEP_UNTIL or STEP_WITHIN)
	if unitType.range >= nearest.range * OUTRANGES and around.distance < within then
		return true
	end
	local health, maxHealth = Spring.GetUnitHealth(unitID)
	if health / maxHealth >= HURT or fighter.hasPulledBack then
		return false
	end
	-- once is enough for the enemies to pick another; after that it had better shoot
	fighter.hasPulledBack = isStepping and not around.isInDanger
	return around.isInDanger
end

---@param x number
---@param z number
---@return number[]
local function toPosition(x, z)
	x = math.max(MAP_EDGE, math.min(x, Game.mapSizeX - MAP_EDGE))
	z = math.max(MAP_EDGE, math.min(z, Game.mapSizeZ - MAP_EDGE))
	return { x, Spring.GetGroundHeight(x, z), z }
end

---@private
---@param unitID UnitID
---@param unitType McpFighterType
---@param fighter McpFighter
---@param around McpSurroundings
---@param stepTag integer?
---@param frame integer
function CombatMicro:step(unitID, unitType, fighter, around, stepTag, frame)
	if not shouldStepBack(unitID, unitType, fighter, around, stepTag ~= nil) then
		if stepTag then
			self:send({ unitID }, CMD.REMOVE, { stepTag })
		end
		return
	end
	if fighter.steppedFrame and frame - fighter.steppedFrame < STEP_FRAMES then
		return
	end
	fighter.steppedFrame = frame
	local length = math.max(math.sqrt(around.awayX ^ 2 + around.awayZ ^ 2), 1e-9)
	local position =
		toPosition(fighter.x + around.awayX / length * STEP_LENGTH, fighter.z + around.awayZ / length * STEP_LENGTH)
	if stepTag then
		self:send({ unitID }, CMD.REMOVE, { stepTag })
	end
	self:send({ unitID }, CMD.INSERT, { 0, CMD.MOVE, CMD.OPT_META, position[1], position[2], position[3] }, { "alt" })
end

---@param fighter McpFighter
---@param outranger McpOutranger?
---@param frame integer
local function followOutranger(fighter, outranger, frame)
	fighter.lost, fighter.destroyed = fighter.lost * FORGETTING, fighter.destroyed * FORGETTING
	fighter.outranger = outranger
	if outranger then
		fighter.sinceFrame = fighter.sinceFrame or frame
		local gap = fighter.gap or outranger.distance
		fighter.gap = gap * AVERAGING + outranger.distance * (1 - AVERAGING)
	else
		fighter.sinceFrame, fighter.gap = nil, nil
	end
end

---@private
---@param unitID UnitID
---@param frame integer
---@param pledged table<UnitID, number> damage that the others are about to do
---@param seen table<UnitID, McpSeenEnemy|false>
---@return UnitID? targetID another than before
function CombatMicro:steerUnit(unitID, frame, pledged, seen)
	local unitType = getType(Spring.GetUnitDefID(unitID))
	local isFighting, stepTag = readQueue(unitID)
	local states = isFighting and Spring.GetUnitStates(unitID)
	if not states or states.firestate < FIRE_AT_WILL then
		self.fighters[unitID] = nil
		return nil
	end
	local fighter = self.fighters[unitID] or { shot = unitType.shot, lost = 0, destroyed = 0 }
	self.fighters[unitID] = fighter
	local x, _, z = Spring.GetUnitPosition(unitID)
	fighter.x, fighter.z = x, z
	local around = lookAround(unitType, x, z, self.teamID, seen)
	local isHeld = states.movestate == HOLD_POSITION and not unitType.holdsByDefault
	if not isHeld then
		self:step(unitID, unitType, fighter, around, stepTag, frame)
	end
	followOutranger(fighter, not isHeld and around.outranger or nil, frame)
	local previousID = fighter.targetID
	fighter.targetID = pickTarget(fighter, unitType, around, pledged)
	return fighter.targetID ~= previousID and fighter.targetID or nil
end

---To be called every frame, as the team. For unsynced code. Each unit has its turn every PERIOD frames, so that a large army
---does not hold up the game.
---@param isLeftAlone fun(unitID: UnitID): boolean
---@param standsFast fun(unitID: UnitID): boolean whether the unit is to fight on, also when it only loses
---@param frame integer
function CombatMicro:steer(isLeftAlone, standsFast, frame)
	if frame % PERIOD == 0 then
		self:forgetGone()
		self:giveUpChases(standsFast, frame)
	end
	local turn = table.filterArray(Spring.GetTeamUnitsByDefs(self.teamID, fighterDefIDs), function(unitID)
		return unitID % PERIOD == frame % PERIOD
	end)
	local pledged, seen, unitIDsByTarget = {}, {}, {}
	if turn[1] then
		for unitID, fighter in pairs(self.fighters) do
			if fighter.targetID and unitID % PERIOD ~= frame % PERIOD then
				pledged[fighter.targetID] = (pledged[fighter.targetID] or 0) + fighter.shot
			end
		end
	end
	for _, unitID in ipairs(turn) do
		if isLeftAlone(unitID) then
			self.fighters[unitID] = nil
		else
			local targetID = self:steerUnit(unitID, frame, pledged, seen)
			if targetID then
				unitIDsByTarget[targetID] = unitIDsByTarget[targetID] or {}
				table.insert(unitIDsByTarget[targetID], unitID)
			end
		end
	end
	for targetID, unitIDs in pairs(unitIDsByTarget) do
		self:send(unitIDs, GameCMD.UNIT_SET_TARGET, { targetID })
	end
end

---@private
function CombatMicro:forgetGone()
	for _, unitID in ipairs(table.sortedKeys(self.fighters)) do
		if Spring.GetUnitTeam(unitID) ~= self.teamID or Spring.GetUnitIsDead(unitID) then
			self.fighters[unitID] = nil
		end
	end
end

---@param unitID UnitID that was hit
---@param unitDefID UnitDefID
---@param damage number
---@param attackerID UnitID?
function CombatMicro:onDamaged(unitID, unitDefID, damage, attackerID)
	local victim, attacker = self.fighters[unitID], attackerID and self.fighters[attackerID]
	if not victim and not attacker then
		return
	end
	local unitType = getType(unitDefID)
	local metal = math.min(damage / unitType.health, 1) * unitType.metal
	if victim then
		victim.lost = victim.lost + metal
	elseif attacker then
		attacker.destroyed = attacker.destroyed + metal
	end
end

---@private
---The nearest turret or factory that is not towards the enemy.
---@param x number
---@param z number
---@param enemy McpOutranger
---@return number[] position
function CombatMicro:findRefuge(x, z, enemy)
	local refugeX, refugeZ
	local nearest = RALLY_RADIUS * RALLY_RADIUS
	for _, unitID in ipairs(Spring.GetTeamUnits(self.teamID)) do
		if getType(Spring.GetUnitDefID(unitID)).isRefuge and not Spring.GetUnitIsBeingBuilt(unitID) then
			local unitX, _, unitZ = Spring.GetUnitPosition(unitID)
			local distance = math.distance2dSquared(x, z, unitX, unitZ)
			local isTowardsEnemy = (unitX - x) * (enemy.x - x) + (unitZ - z) * (enemy.z - z) > 0
			if not isTowardsEnemy and distance < nearest then
				refugeX, refugeZ, nearest = unitX, unitZ, distance
			end
		end
	end
	if refugeX then
		return toPosition(refugeX, refugeZ)
	end
	local scale = RALLY_DISTANCE / math.max(math.sqrt(math.distance2dSquared(x, z, enemy.x, enemy.z)), 1)
	return toPosition(x - (enemy.x - x) * scale, z - (enemy.z - z) * scale)
end

---Has units fall back that lose to enemies which outrange them and don't let them come closer. Their `fight` ends, so that
---the client can think of something else.
---@private
---@param standsFast fun(unitID: UnitID): boolean
---@param frame integer
function CombatMicro:giveUpChases(standsFast, frame)
	for _, unitID in ipairs(table.sortedKeys(self.fighters)) do
		local fighter = self.fighters[unitID]
		local outranger = fighter and fighter.outranger -- nil for one that has just been sent away
		if
			outranger
			and frame - fighter.sinceFrame >= CHASE_FRAMES
			and fighter.gap - outranger.distance < CLOSING_IN
		then
			local unitIDs, lost, destroyed, metal = {}, 0, 0, 0
			for otherID, other in pairs(self.fighters) do
				if
					math.distance2dSquared(fighter.x, fighter.z, other.x, other.z)
					<= TOGETHER_RADIUS * TOGETHER_RADIUS
				then
					if not standsFast(otherID) then
						unitIDs[#unitIDs + 1] = otherID
					end
					lost, destroyed = lost + other.lost, destroyed + other.destroyed
					metal = metal + getType(Spring.GetUnitDefID(otherID)).metal
				end
			end
			if unitIDs[1] and lost > WORST_TRADE * destroyed and lost > LEAST_LOSS * metal then
				table.sort(unitIDs)
				self:sendAway(unitIDs, fighter, outranger, frame)
			end
		end
	end
end

---@private
---@param unitIDs UnitID[]
---@param fighter McpFighter
---@param outranger McpOutranger
---@param frame integer
function CombatMicro:sendAway(unitIDs, fighter, outranger, frame)
	local position = self:findRefuge(fighter.x, fighter.z, outranger)
	self:send(unitIDs, CMD.MOVE, position, { MARK })
	for _, unitID in ipairs(unitIDs) do
		self.fighters[unitID] = nil
		self.awayUntil[unitID] = frame + AWAY_FRAMES
	end
	if not self.toldFrame or frame - self.toldFrame >= TELL_FRAMES then
		self.toldFrame = frame
		self.tell({
			event = "fell_back",
			count = #unitIDs,
			x = math.floor(fighter.x),
			z = math.floor(fighter.z),
			to_x = math.floor(position[1]),
			to_z = math.floor(position[3]),
			enemy = { name = outranger.name, x = math.floor(outranger.x), z = math.floor(outranger.z) },
		})
	end
end

---Whether the unit has just fallen back, and nothing but an order of the client should send it off again.
---@param unitID UnitID
---@return boolean
function CombatMicro:isAway(unitID)
	local untilFrame = self.awayUntil[unitID]
	if untilFrame and Spring.GetGameFrame() >= untilFrame then
		self.awayUntil[unitID], untilFrame = nil, nil
	end
	return untilFrame ~= nil
end

return CombatMicro
