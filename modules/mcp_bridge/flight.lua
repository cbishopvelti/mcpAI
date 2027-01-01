-- Builders that reclaim with `flee` run from enemies, and go on when those are gone. They keep their orders meanwhile: a
-- marked move goes in front of the queue, so that whatever the client or a person orders replaces it as usual.

local EnemyGroups = require("modules/mcp_bridge/enemy_groups")
local EnemyMemory = require("modules/mcp_bridge/enemy_memory")
local OrderMessage = require("modules/mcp_bridge/order_message")
local unitKinds = require("modules/mcp_bridge/unit_kinds")

local GAME_SPEED = Game.gameSpeed
local WARNING_SECONDS = 10 -- that an enemy needs to have the builder in range
local MAX_REACH = 2000 -- elmos, for enemies that can move
local TURRET_MARGIN = 100 -- elmos
local UNKNOWN_REACH = 1000 -- elmos, of a moving dot on radar
local HIT_FRAMES = 10 * GAME_SPEED -- in which a hit counts as danger
local CALM_FRAMES = 15 * GAME_SPEED -- without danger, after which it goes back. It often was the only one to see the enemy
local GIVE_UP_FRAMES = 90 * GAME_SPEED -- after which it drops the reclaim orders, so that the client hears of it
local ARRIVE_FRAMES = 2 * GAME_SPEED -- for an order to show up in the queue
local REFUGE_RADIUS = 5000 -- elmos
local REFUGE_GAP = 150 -- elmos between the builder and the building that it flees to
local AWAY_DISTANCE = 900 -- elmos, without such a building
local MAP_EDGE = 50 -- elmos

---@class McpFleer
---@field teamID TeamID
---@field orderedFrame integer
---@field hitFrame integer? when it was last hit
---@field hitX number? who did it, if the team knows
---@field hitZ number?
---@field sinceFrame integer? when it fled; nil while it works
---@field dangerFrame integer? when there last was danger
---@field x number? where it was when it fled
---@field z number?
---@field refuge number[]?

-- in GG because every file that includes this one gets its own copy
local fleers = table.ensureTable(GG, "mcpFleers") ---@type table<UnitID, McpFleer>

local Flight = {}

---To be called for each order that replaces what the units do.
---@param unitIDs UnitID[]
function Flight.Forget(unitIDs)
	for _, unitID in ipairs(unitIDs) do
		fleers[unitID] = nil
	end
end

---@param teamID TeamID
---@param unitIDs UnitID[] which flee as long as they have a reclaim order
function Flight.Watch(teamID, unitIDs)
	for _, unitID in ipairs(unitIDs) do
		if (UnitDefs[Spring.GetUnitDefID(unitID)].speed or 0) > 0 then
			local fleer = fleers[unitID] or { teamID = teamID }
			fleer.orderedFrame = Spring.GetGameFrame()
			fleers[unitID] = fleer
		end
	end
end

---To be called as the team, when an enemy hits one of the team's units.
---@param unitID UnitID
---@param attackerID UnitID? nil when it is gone
function Flight.OnHit(unitID, attackerID)
	local fleer = fleers[unitID]
	if fleer then
		local x, z, _
		if attackerID then
			x, _, z = Spring.GetUnitPosition(attackerID)
		end
		fleer.hitFrame, fleer.hitX, fleer.hitZ = Spring.GetGameFrame(), x, z
	end
end

---@class McpDanger
---@field x number? nil when the team does not know where it is
---@field z number?

---@param contacts McpContact[]
---@param memories McpMemory[]
---@param x number
---@param z number
---@param isAircraft boolean
---@return McpDanger? the nearest enemy that can fire at the place, or can in some seconds
function Flight.FindDanger(contacts, memories, x, z, isAircraft)
	local nearest
	local nearestDistance = math.huge
	local function check(enemy, reach)
		local distance = math.distance2dSquared(enemy.x, enemy.z, x, z)
		if reach > 0 and distance <= reach * reach and distance < nearestDistance then
			nearest, nearestDistance = enemy, distance
		end
	end
	for _, memory in ipairs(memories) do
		local range = unitKinds.GetRangeAgainst(UnitDefs[memory.defID], isAircraft)
		-- one that the team sees may be unfinished, or gone
		if range > 0 and not Spring.GetUnitIsBeingBuilt(memory.unitID) then
			check(memory, range + TURRET_MARGIN)
		end
	end
	for _, contact in ipairs(contacts) do
		local unitDef = UnitDefs[contact.defID]
		local isMoving = EnemyGroups.IsMoving(contact)
		local isLeaving = isMoving and (x - contact.x) * contact.speedX + (z - contact.z) * contact.speedZ < 0
		if not unitDef then
			check(contact, isMoving and not isLeaving and UNKNOWN_REACH or 0)
		elseif (unitDef.speed or 0) > 0 then
			local range = unitKinds.GetRangeAgainst(unitDef, isAircraft)
			local run = isLeaving and 0 or unitDef.speed * WARNING_SECONDS
			check(contact, range > 0 and math.min(range + run, math.max(range, MAX_REACH)) or 0)
		end
	end
	return nearest
end

---@param x number
---@param z number
---@return number[]
local function toPosition(x, z)
	x = math.max(MAP_EDGE, math.min(x, Game.mapSizeX - MAP_EDGE))
	z = math.max(MAP_EDGE, math.min(z, Game.mapSizeZ - MAP_EDGE))
	return { x, Spring.GetGroundHeight(x, z), z }
end

---@param fromX number
---@param fromZ number
---@param toX number
---@param toZ number
---@param distance number
---@return number x at this distance from the first place, on the side of the second
---@return number z
local function goTowards(fromX, fromZ, toX, toZ, distance)
	local scale = distance / math.max(math.sqrt(math.distance2dSquared(fromX, fromZ, toX, toZ)), 1)
	return fromX + (toX - fromX) * scale, fromZ + (toZ - fromZ) * scale
end

---@param x number
---@param z number
---@param danger McpDanger one whose place is known
---@return number[] position straight away from it
function Flight.GetWayOut(x, z, danger)
	return toPosition(goTowards(x, z, danger.x, danger.z, -AWAY_DISTANCE))
end

---Picks the nearest turret or factory that is safe itself, and that the builder gets to before the enemy does.
---@param teamID TeamID
---@param x number
---@param z number
---@param danger McpDanger
---@param isSafe fun(x: number, z: number): boolean
---@return number[]? position nil when there is nowhere to go
function Flight.FindRefuge(teamID, x, z, danger, isSafe)
	local candidates = {}
	for _, unitID in ipairs(Spring.GetTeamUnits(teamID)) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		local unitDef = UnitDefs[unitDefID]
		local isRefuge = unitDef.isFactory or (unitDef.speed or 0) == 0 and unitKinds.GetKind(unitDefID) == "combat"
		if isRefuge and not Spring.GetUnitIsBeingBuilt(unitID) then
			local unitX, _, unitZ = Spring.GetUnitPosition(unitID)
			local distance = math.distance2dSquared(x, z, unitX, unitZ)
			local enemyDistance = danger.x and math.distance2dSquared(danger.x, danger.z, unitX, unitZ) or math.huge
			if distance <= REFUGE_RADIUS * REFUGE_RADIUS and distance < enemyDistance then
				candidates[#candidates + 1] = { x = unitX, z = unitZ, distance = distance }
			end
		end
	end
	table.sort(candidates, function(a, b)
		return a.distance < b.distance
	end)
	for _, candidate in ipairs(candidates) do
		if isSafe(candidate.x, candidate.z) then
			return toPosition(goTowards(candidate.x, candidate.z, x, z, REFUGE_GAP))
		end
	end
	if not danger.x then
		return nil
	end
	local position = Flight.GetWayOut(x, z, danger)
	return isSafe(position[1], position[3]) and position or nil
end

---@param unitID UnitID
---@param teamID TeamID
---@param commandID integer
---@param params number[]
---@param options string[]
local function send(unitID, teamID, commandID, params, options)
	Spring.SendLuaRulesMsg(OrderMessage.Encode({
		teamID = teamID,
		unitIDs = { unitID },
		commandID = commandID,
		params = params,
		options = options,
	}))
end

---@param unitID UnitID
---@return boolean isReclaiming whether that is what it does, or will do once it is back
---@return integer? stepTag of the move that this file put in front
---@return integer[] reclaimTags the last order first. An area order that loses the one in front of it, for a single wreck, makes another
local function readQueue(unitID)
	local stepTag, isReclaiming
	local reclaimTags = {}
	for i, command in ipairs(Spring.GetUnitCommands(unitID, -1) or {}) do
		if i == 1 and command.id == CMD.MOVE and command.options.meta then
			stepTag = command.tag
		else
			-- a way around enemies begins with moves
			if isReclaiming == nil and command.id ~= CMD.MOVE then
				isReclaiming = command.id == CMD.RECLAIM
			end
			if command.id == CMD.RECLAIM then
				table.insert(reclaimTags, 1, command.tag)
			end
		end
	end
	return isReclaiming or false, stepTag, reclaimTags
end

---@param fleer McpFleer
---@param x number
---@param z number
---@param find fun(x: number, z: number): McpDanger?
---@param frame integer
---@return McpDanger?
local function findDangerFor(fleer, x, z, find, frame)
	local danger = find(x, z)
	if danger then
		return danger
	elseif fleer.hitFrame and frame - fleer.hitFrame < HIT_FRAMES then
		return { x = fleer.hitX, z = fleer.hitZ }
	end
	return fleer.x and find(fleer.x, fleer.z) or nil
end

---@param unitID UnitID
---@param fleer McpFleer
---@param contacts McpContact[]
---@param memories McpMemory[]
---@param mayGo fun(unitID: UnitID, x: number, z: number): boolean
---@param frame integer
local function steer(unitID, fleer, contacts, memories, mayGo, frame)
	local isReclaiming, stepTag, reclaimTags = readQueue(unitID)
	if not reclaimTags[1] then
		if frame - fleer.orderedFrame >= ARRIVE_FRAMES then
			fleers[unitID] = nil
		end
		return
	elseif not isReclaiming then
		return -- something else comes first
	end
	local isAircraft = UnitDefs[Spring.GetUnitDefID(unitID)].canFly or false
	local function find(x, z)
		return Flight.FindDanger(contacts, memories, x, z, isAircraft)
	end
	local x, _, z = Spring.GetUnitPosition(unitID)
	local danger = findDangerFor(fleer, x, z, find, frame)
	if danger then
		fleer.dangerFrame = frame
	elseif not fleer.sinceFrame then
		return
	end

	local isCalm = frame - fleer.dangerFrame >= CALM_FRAMES
	local isHopeless = fleer.sinceFrame and frame - fleer.sinceFrame >= GIVE_UP_FRAMES
	if isCalm or isHopeless then
		local tags = isHopeless and not isCalm and reclaimTags or {}
		tags[#tags + 1] = stepTag
		if tags[1] then
			send(unitID, fleer.teamID, CMD.REMOVE, tags, {})
		end
		fleer.sinceFrame, fleer.x, fleer.z, fleer.refuge = nil, nil, nil, nil
		return
	end
	local isFollowed = find(x, z) ~= nil
	if stepTag and not isFollowed then
		return
	end
	-- without a new danger it waits where it fled to
	local position = not isFollowed and fleer.refuge
		or Flight.FindRefuge(fleer.teamID, x, z, danger or {}, function(placeX, placeZ)
			return not find(placeX, placeZ) and mayGo(unitID, placeX, placeZ)
		end)
	if not position then
		return
	end
	if not fleer.sinceFrame then
		fleer.sinceFrame, fleer.x, fleer.z = frame, x, z
	end
	fleer.refuge = position
	if stepTag then
		send(unitID, fleer.teamID, CMD.REMOVE, { stepTag }, {})
	end
	local step = { 0, CMD.MOVE, CMD.OPT_META, position[1], position[2], position[3] }
	send(unitID, fleer.teamID, CMD.INSERT, step, { "alt" })
end

---To be called as the team, about once a second.
---@param teamID TeamID
---@param contacts McpContact[] the enemies in sight or on radar
---@param mayGo fun(unitID: UnitID, x: number, z: number): boolean
---@param frame integer
function Flight.Tick(teamID, contacts, mayGo, frame)
	local memories ---@type McpMemory[]?
	for _, unitID in ipairs(table.sortedKeys(fleers)) do
		local fleer = fleers[unitID]
		if fleer.teamID == teamID then
			if Spring.GetUnitTeam(unitID) ~= teamID or Spring.GetUnitIsDead(unitID) then
				fleers[unitID] = nil
			else
				memories = memories or EnemyMemory.GetAll(teamID)
				steer(unitID, fleer, contacts, memories, mayGo, frame)
			end
		end
	end
end

---For a saved game.
---@param teamID TeamID
---@return table<UnitID, McpFleer>
function Flight.Export(teamID)
	local kept = {}
	for unitID, fleer in pairs(fleers) do
		if fleer.teamID == teamID then
			kept[unitID] = fleer
		end
	end
	return kept
end

---@param kept table<UnitID, McpFleer>? from Export
function Flight.Import(kept)
	for unitID, fleer in pairs(kept or {}) do
		fleers[unitID] = fleer
	end
end

return Flight
