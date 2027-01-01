-- Has units run, and cloak if they can, from enemies that are too strong for them, such as a commander. They keep their
-- orders: marked moves go in front of the queue, so they go on with them once it is calm.

local CommanderWatch = require("modules/mcp_bridge/commander_watch")
local EnemyMemory = require("modules/mcp_bridge/enemy_memory")
local Flight = require("modules/mcp_bridge/flight")
local Routes = require("modules/mcp_bridge/routes")
local Troops = require("modules/mcp_bridge/standing_orders/troops")

local GAME_SPEED = Game.gameSpeed
local CALM_FRAMES = 15 * GAME_SPEED -- without danger, after which a unit goes on
local GIVE_UP_FRAMES = 90 * GAME_SPEED -- after which it drops its orders, if the danger is where they lead
local ARRIVE_FRAMES = GAME_SPEED -- for an order to show up in the queue
local ARRIVED_RADIUS = 250 -- elmos
local REMEMBER_FRAMES = 60 * GAME_SPEED -- in which enemies that went out of sight still count where they were seen
local LOW_HEALTH = 0.5
local QUEUE_READ = 20
local CLOAK_SECONDS = 5 -- that there must be energy for to begin with, beyond the reserve
local ENERGY_RESERVE = 0.3 -- of the storage, which stays for the rest of the team

local Evade = {} ---@type McpStandingOrder

function Evade.read(params)
	local x, z
	if params.x ~= nil or params.z ~= nil then
		x, z = Troops.ReadPoint(params)
		if not x then
			return nil, z --[[@as string]]
		end
	end
	if params.cloak ~= nil and type(params.cloak) ~= "boolean" then
		return nil, "cloak must be true or false"
	end
	return { x = x, z = z, cloak = params.cloak ~= false }
end

function Evade.start() end

---@param unitID UnitID
---@return integer[] stepTags of the moves that were put in front
---@return Command? nextCommand what the unit does after them
local function readQueue(unitID)
	local stepTags = {}
	for _, command in ipairs(Spring.GetUnitCommands(unitID, QUEUE_READ) or {}) do
		if command.id ~= CMD.MOVE or not command.options.meta then
			return stepTags, command
		end
		stepTags[#stepTags + 1] = command.tag
	end
	return stepTags
end

---@param command Command?
---@return number? x nil when it leads to no known place
---@return number? z
local function getGoal(command)
	local params = command and command.params or {}
	if params[3] then
		return params[1], params[3]
	elseif params[1] and params[1] < Game.maxUnits then
		local x, _, z = Spring.GetUnitPosition(params[1])
		return x, z
	end
end

---@param troops McpTroops
---@param unitID UnitID
---@param isMoving boolean
---@param isOn boolean whether it goes on, so that the cloak does not go on and off
---@return boolean
local function hasEnergyToCloak(troops, unitID, isMoving, isOn)
	local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
	local cost = isMoving and unitDef.cloakCostMoving or unitDef.cloakCost or 0
	local current, storage = Spring.GetTeamResources(troops.teamID, "energy")
	return current - (isOn and 0 or cost * CLOAK_SECONDS) >= storage * ENERGY_RESERVE
end

---@param troops McpTroops
---@param member McpGroupMember
---@param isWanted boolean
local function setCloak(troops, member, isWanted)
	local evasion = member.evade --[[@as McpEvasion]]
	if isWanted ~= (evasion.hasCloaked or false) then
		evasion.hasCloaked = isWanted
		troops.command({ member.unitID }, GameCMD.WANT_CLOAK, { isWanted and 1 or 0 })
	end
end

---@param troops McpTroops
---@param member McpGroupMember
---@param stepTags integer[]
local function dropSteps(troops, member, stepTags)
	if stepTags[1] then
		troops.command({ member.unitID }, CMD.REMOVE, stepTags)
	end
end

---@param troops McpTroops
---@param member McpGroupMember
---@param stepTags integer[]
local function endEvasion(troops, member, stepTags)
	setCloak(troops, member, false)
	dropSteps(troops, member, stepTags)
	member.evade, member.sentFrame = nil, nil
end

---@param troops McpTroops
---@param member McpGroupMember
---@param stepTags integer[]
---@param to number[]
local function goTo(troops, member, stepTags, to)
	local unitID = member.unitID
	local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
	local steps = {}
	if Routes.CanTell(unitDef) then
		local from = { Spring.GetUnitPosition(unitID) }
		local points = Routes.Find(unitDef, from, to)
		local found = Routes.GetEnemies(troops.teamID, unitDef.canFly or false, troops.enemies)
		steps = points and Routes.FindDetour(unitDef, from, to, points, found) or steps
	end
	dropSteps(troops, member, stepTags)
	for i = 1, #steps + 1 do
		local step = steps[i] or to
		local params = { i - 1, CMD.MOVE, CMD.OPT_META, step[1], step[2], step[3] }
		troops.command({ unitID }, CMD.INSERT, params, { "alt" })
	end
	member.evade.stepFrame = troops.frame
end

---@param troops McpTroops
---@param order table
---@param member McpGroupMember
---@param danger McpDanger
---@param isDangerous fun(x: number, z: number): boolean
---@return number[]? place
local function findPlace(troops, order, member, danger, isDangerous)
	if order.x and not isDangerous(order.x, order.z) then
		return Troops.ToPosition(order.x, order.z)
	end
	local x, _, z = Spring.GetUnitPosition(member.unitID)
	return Flight.FindRefuge(troops.teamID, x, z, danger, function(placeX, placeZ)
		return not isDangerous(placeX, placeZ) and Troops.IsInBounds(troops.orders, placeX, placeZ)
	end) or danger.x and Flight.GetWayOut(x, z, danger) or nil -- with nowhere safe, further away is still better
end

---Whether the unit is to be left alone, because something that matters more commands it.
---@param troops McpTroops
---@param member McpGroupMember
---@return boolean
local function isExempt(troops, member)
	return member.retreat == "away"
		or member.direct ~= nil and member.direct.isByPerson
		or troops.isCommitted(member.unitID)
end

---@param troops McpTroops
---@param order table
---@param member McpGroupMember
---@param contacts McpContact[]
---@param lurking McpContact[] those, and the ones that were there a moment ago
---@param memories McpMemory[]
local function watch(troops, order, member, contacts, lurking, memories)
	local unitID = member.unitID
	local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
	local stepTags, nextCommand = readQueue(unitID)
	local evasion = member.evade
	if isExempt(troops, member) then
		if evasion then
			endEvasion(troops, member, stepTags)
		end
		return
	end

	local current, full = Spring.GetUnitHealth(unitID)
	local health = math.max(current / full, 0)
	local isLosing = health < LOW_HEALTH and health < (member.health or 0)
	member.health = health
	local worth = (unitDef.maxWeaponRange or 0) > 0 and unitDef.metalCost or 1
	local enough = math.min(CommanderWatch.THREAT_METAL, worth) * health
	---@param among McpContact[]
	---@param x number
	---@param z number
	---@return McpCommanderThreat? threat only when it is too strong
	local function findThreat(among, x, z)
		local threat, isStrong = CommanderWatch.FindThreat(troops.teamID, unitID, among, x, z, enough)
		return isStrong and threat or nil
	end

	local x, _, z = Spring.GetUnitPosition(unitID)
	local threat = findThreat(contacts, x, z)
	local isInDanger = threat ~= nil or isLosing
	if not evasion and not isInDanger then
		return
	end
	local isNew = not evasion
	evasion = evasion or { sinceFrame = troops.frame }
	member.evade = evasion
	if isNew then
		Flight.Forget({ unitID })
		troops.report("evade", unitDef.name, x, z)
	end
	local goalX, goalZ = getGoal(nextCommand)
	if isInDanger or goalX and findThreat(lurking, goalX, goalZ) then
		evasion.dangerFrame = troops.frame
	end

	if troops.frame - evasion.dangerFrame >= CALM_FRAMES then
		endEvasion(troops, member, stepTags)
		return
	elseif not isInDanger and troops.frame - evasion.sinceFrame >= GIVE_UP_FRAMES then
		endEvasion(troops, member, {})
		troops.command({ unitID }, CMD.STOP, {})
		return
	end

	local function isDangerous(placeX, placeZ)
		return Flight.FindDanger(contacts, memories, placeX, placeZ, unitDef.canFly or false) ~= nil
	end
	local place = evasion.place
	local isThere = place ~= nil and Troops.GetDistance(unitID, place[1], place[3]) <= ARRIVED_RADIUS
	if isInDanger and (not place or isThere or isDangerous(place[1], place[3])) then
		local found = findPlace(troops, order, member, threat or {}, isDangerous)
		if
			found
			and (not place or math.distance2dSquared(found[1], found[3], place[1], place[3]) > ARRIVED_RADIUS ^ 2)
		then
			evasion.place, place, isThere = found, found, false
			goTo(troops, member, stepTags, found)
		end
	end
	-- an order that came since took the place of the steps, or the unit is about to go back
	local isOrderDue = troops.frame - (evasion.stepFrame or 0) > ARRIVE_FRAMES
	if place and not stepTags[1] and isOrderDue and (nextCommand or not isThere) then
		goTo(troops, member, stepTags, place)
	end
	if order.cloak and unitDef.canCloak and (evasion.hasCloaked or not Spring.GetUnitIsCloaked(unitID)) then
		setCloak(troops, member, hasEnergyToCloak(troops, unitID, not isThere, evasion.hasCloaked or false))
	end
end

function Evade.tick(troops, order)
	local contacts, memories = troops.enemies:getVisible(), EnemyMemory.GetAll(troops.teamID)
	local lurking = {}
	for _, contact in ipairs(contacts) do
		lurking[#lurking + 1] = contact
	end
	for _, troop in ipairs(troops.enemies:getRemembered()) do
		local isRecent = troops.frame - troop.frame <= REMEMBER_FRAMES
		if isRecent and not Spring.IsPosInLos(troop.x, Spring.GetGroundHeight(troop.x, troop.z), troop.z) then
			lurking[#lurking + 1] = troop
		end
	end
	for _, member in ipairs(troops.members) do
		if Troops.GetType(member.unitID).isMobile then
			watch(troops, order, member, contacts, lurking, memories)
		end
	end
end

function Evade.stop(troops)
	for _, member in ipairs(troops.members) do
		if member.evade then
			endEvasion(troops, member, (readQueue(member.unitID)))
		end
	end
end

function Evade.isStandingBy(member)
	return member.evade ~= nil
end

function Evade.describe(troops, order)
	local away = {}
	for _, member in ipairs(troops.members) do
		if member.evade then
			away[#away + 1] = member.unitID
		end
	end
	return { x = order.x, z = order.z, cloak = order.cloak, evading = away }
end

return Evade
