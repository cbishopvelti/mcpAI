-- The groups that a client puts its units in, and the standing orders of each. Runs in the gadget's unsynced half, as
-- the client's team.

local Defend = require("modules/mcp_bridge/standing_orders/defend")
local EnemyMemory = require("modules/mcp_bridge/enemy_memory")
local Errands = require("modules/mcp_bridge/errands")
local OrderMessage = require("modules/mcp_bridge/order_message")
local OrderNames = require("modules/mcp_bridge/order_names")
local Pursuits = require("modules/mcp_bridge/pursuits")
local StandingOrders = require("modules/mcp_bridge/standing_orders")
local Troops = require("modules/mcp_bridge/standing_orders/troops")
local UnitKinds = require("modules/mcp_bridge/unit_kinds")

local MAX_GROUPS = 50
local MAX_NAME_LENGTH = 40
local MOST = 0.8 -- share of a group within its `spread`
local NO_ORDER = "none"
-- Each has all of the group go somewhere, so a group can have only one.
local POSTS = { "defend", "attack_when_gathered", "scout" }
-- The standing orders that a group keeps while a script commands it.
local BESIDE_SCRIPTS = { retreat = true, withdraw = true, avoid_guns = true, stay_within = true, evade = true }
-- After its direct order a unit stays idle for so long before the group has it back, so that another order can follow.
local RETURN_FRAMES = 5 * Game.gameSpeed
-- A person may have put it there on purpose, and is slower.
local RETURN_FRAMES_PERSON = 30 * Game.gameSpeed
local JOIN_KINDS = { combat = true, builder = true }

local KINDS, SEQUENCE = StandingOrders.KINDS, StandingOrders.SEQUENCE

---@class McpGroup
---@field name string
---@field members table<UnitID, McpGroupMember>
---@field factoryIDs UnitID[]
---@field joinKind "combat"|"builder"
---@field orders table<string, table> by kind
---@field isEmptyReported boolean
---@field isScripted boolean? whether a script commands it

---@class McpGroupsCallbacks
---@field isIdle fun(unitID: UnitID): boolean
---@field record fun(event: table)
---@field enemies McpEnemyGroups
---@field findFront fun(unitIDs: UnitID[]): number?, number?
---@field assess fun(unitIDs: UnitID[], x: number, z: number, areAllThere: boolean?): McpOdds
---@field onReturned fun(group: string, unitIDs: UnitID[]) called when a group with a script has units back, or gets more

---@class McpGroups
---@field private teamID TeamID
---@field private callbacks McpGroupsCallbacks
---@field private groups table<string, McpGroup>
---@field private calls table<UnitID, McpCallForHelp> since the last turn, by the builder that was hit or the enemy that hit from afar
---@field private groupByUnitID table<UnitID, McpGroup> a unit is in one group at most
---@field private errands McpErrands of all units of the team, also of those in no group
---@field private pursuits McpPursuits likewise
local Groups = {}
Groups.__index = Groups

---@param name any
---@return string
local function getMissingText(name)
	return string.format("There is no group %s; set_group makes one", tostring(name))
end

---@param teamID TeamID
---@return McpGroups
function Groups.new(teamID)
	return setmetatable({
		teamID = teamID,
		groups = {},
		groupByUnitID = {},
		calls = {},
		errands = Errands.new(),
		pursuits = Pursuits.new(teamID),
	}, Groups)
end

---For a saved game.
---@return table state shares its tables with these groups
function Groups:export()
	return {
		groups = self.groups,
		groupByUnitID = self.groupByUnitID,
		errands = self.errands:export(),
		pursuits = self.pursuits:export(),
	}
end

---Takes the place of all groups. Which of them have a script is for the scripts to say.
---@param state table from export
function Groups:import(state)
	self.groups, self.groupByUnitID = state.groups, state.groupByUnitID
	self.errands:import(state.errands)
	self.pursuits:import(state.pursuits)
	for _, group in pairs(self.groups) do
		group.isScripted = nil
	end
end

---To be called before anything else.
---@param callbacks McpGroupsCallbacks
function Groups:connect(callbacks)
	self.callbacks = callbacks
end

---@param unitID any
---@return boolean
function Groups:isOwnUnit(unitID)
	return type(unitID) == "number"
		and unitID % 1 == 0
		and Spring.GetUnitTeam(unitID) == self.teamID
		and not Spring.GetUnitIsDead(unitID)
end

---@private
---@param unitID UnitID
function Groups:drop(unitID)
	local group = self.groupByUnitID[unitID]
	if group then
		group.members[unitID] = nil
		self.groupByUnitID[unitID] = nil
	end
end

---Adding a member again makes it new to the standing orders.
---@private
---@param group McpGroup
---@param unitID UnitID
function Groups:add(group, unitID)
	self:drop(unitID)
	group.members[unitID] = { unitID = unitID, isReleased = false }
	group.isEmptyReported = false
	self.groupByUnitID[unitID] = group
end

---@private
---@param group McpGroup
function Groups:prune(group)
	for _, unitID in ipairs(table.sortedKeys(group.members)) do
		if not self:isOwnUnit(unitID) then
			self:drop(unitID)
		end
	end
	group.factoryIDs = table.filterArray(group.factoryIDs, function(unitID)
		return self:isOwnUnit(unitID)
	end)
end

---@private
---@param group McpGroup
---@return McpTroops
function Groups:getTroops(group)
	local members = {}
	for _, unitID in ipairs(table.sortedKeys(group.members)) do
		if self:isOwnUnit(unitID) and not Spring.GetUnitIsBeingBuilt(unitID) then
			members[#members + 1] = group.members[unitID]
		end
	end
	return {
		teamID = self.teamID,
		frame = Spring.GetGameFrame(),
		members = members,
		orders = group.orders,
		isTaken = {},
		isIdle = self.callbacks.isIdle,
		enemies = self.callbacks.enemies,
		findFront = self.callbacks.findFront,
		assess = self.callbacks.assess,
		isCommitted = function(unitID)
			return self.errands:isCommitted(unitID)
		end,
		send = function(unitIDs, commandID, params, isTogether, isCommitted)
			Spring.SendLuaRulesMsg(OrderMessage.Encode({
				teamID = self.teamID,
				unitIDs = unitIDs,
				commandID = commandID,
				params = params,
				options = {},
			}))
			self:onOrder(unitIDs, {
				commandID = commandID,
				params = params,
				isTogether = isTogether,
				isCommitted = isCommitted,
			})
		end,
		tell = function(event)
			event.group = group.name
			self.callbacks.record(event)
		end,
		command = function(unitIDs, commandID, params, options)
			Spring.SendLuaRulesMsg(OrderMessage.Encode({
				teamID = self.teamID,
				unitIDs = unitIDs,
				commandID = commandID,
				params = params,
				options = options or {},
			}))
		end,
		report = function(kind, unitName, x, z)
			self.callbacks.record({
				event = "standing_order_fired",
				group = group.name,
				order = kind,
				name = unitName,
				x = math.floor(x),
				z = math.floor(z),
			})
		end,
		finish = function(kind, reason)
			group.orders[kind] = nil
			self.callbacks.record({
				event = "standing_order_ended",
				group = group.name,
				order = kind,
				reason = reason,
			})
		end,
	}
end

---How far the units are from the middle of them all.
---@param places { x: number, z: number }[]
---@param x number
---@param z number
---@return integer? spread within which most of them are, nil for a single unit
---@return integer? farthest
local function measureSpread(places, x, z)
	if not places[2] then
		return nil
	end
	local distances = {}
	for i, place in ipairs(places) do
		distances[i] = math.sqrt(math.distance2dSquared(place.x, place.z, x, z))
	end
	table.sort(distances)
	return math.floor(distances[math.ceil(#distances * MOST)] + 0.5), math.floor(distances[#distances] + 0.5)
end

---@private
---@param group McpGroup
---@param withUnitIDs boolean lists the units by type, instead of counting them
---@return table
function Groups:describe(group, withUnitIDs)
	self:prune(group)
	local troops = self:getTroops(group)
	local units, currentOrders = {}, {}
	local count, sumHealth, sumX, sumZ = 0, 0, 0, 0
	local onDirectOrders, places = {}, {}
	for _, unitID in ipairs(table.sortedKeys(group.members)) do
		if group.members[unitID].direct then
			onDirectOrders[#onDirectOrders + 1] = unitID
		end
		local unitDefID = Spring.GetUnitDefID(unitID)
		local name = UnitDefs[unitDefID].name
		local isFactory = UnitKinds.GetKind(unitDefID) == "factory"
		local order = OrderNames.GetCurrent(unitID, isFactory) or NO_ORDER
		if withUnitIDs then
			units[name] = units[name] or {}
			table.insert(units[name], unitID)
		else
			units[name] = (units[name] or 0) + 1
		end
		currentOrders[order] = (currentOrders[order] or 0) + 1
		local health, maxHealth = Spring.GetUnitHealth(unitID)
		local x, _, z = Spring.GetUnitPosition(unitID)
		count = count + 1
		places[count] = { x = x, z = z }
		sumHealth, sumX, sumZ = sumHealth + health / maxHealth, sumX + x, sumZ + z
	end
	local spread, farthest = measureSpread(places, sumX / count, sumZ / count)
	local standingOrders = {}
	for kind, order in pairs(group.orders) do
		standingOrders[kind] = KINDS[kind].describe(troops, order)
	end
	return {
		group = group.name,
		units = units,
		health = sumHealth / count < 0.995 and math.floor(sumHealth / count * 100 + 0.5) / 100 or nil,
		x = count > 0 and math.floor(sumX / count) or nil,
		z = count > 0 and math.floor(sumZ / count) or nil,
		spread = spread,
		farthest = farthest,
		orders = currentOrders,
		join_from = group.factoryIDs[1] and group.factoryIDs or nil,
		join_kind = group.factoryIDs[1] and group.joinKind or nil,
		on_direct_orders = onDirectOrders[1] and (withUnitIDs and onDirectOrders or #onDirectOrders) or nil,
		standing_orders = standingOrders,
		script = group.isScripted or nil,
	}
end

--------------------------------------------------------------------------------
-- For the game ----------------------------------------------------------------

---Has the members back that are done with their direct orders.
---@private
---@param group McpGroup
function Groups:takeBack(group)
	local frame, returned = Spring.GetGameFrame(), {}
	for _, unitID in ipairs(table.sortedKeys(group.members)) do
		local member = group.members[unitID]
		local direct = member.direct
		if direct and not self.callbacks.isIdle(unitID) then
			direct.idleFrame = nil
		elseif direct then
			direct.idleFrame = direct.idleFrame or frame
			if frame - direct.idleFrame >= (direct.isByPerson and RETURN_FRAMES_PERSON or RETURN_FRAMES) then
				Troops.TakeBack(member)
				if not member.retreat and not member.withdraw and not member.evade then
					returned[#returned + 1] = unitID
				end
			end
		end
	end
	if group.isScripted and returned[1] then
		self.callbacks.onReturned(group.name, returned)
	end
end

---Whether the unit's group lets it go there.
---@param unitID UnitID
---@param x number
---@param z number
---@param margin number?
---@return boolean
function Groups:mayGo(unitID, x, z, margin)
	local group = self.groupByUnitID[unitID]
	return group == nil or Troops.IsInBounds(group.orders, x, z, margin)
end

---To be called once a second.
function Groups:tick()
	self.pursuits:tick(function(unitID)
		return self:isOwnUnit(unitID)
	end, self.callbacks.enemies, (Spring.GetGameFrame()))
	self:answerCalls()
	for _, name in ipairs(table.sortedKeys(self.groups)) do
		local group = self.groups[name]
		self:prune(group)
		if not next(group.members) and not group.factoryIDs[1] and not group.isEmptyReported then
			group.isEmptyReported = true
			self.callbacks.record({ event = "group_empty", group = name })
		end
		self:takeBack(group)
		local troops = self:getTroops(group)
		for _, kind in ipairs(SEQUENCE) do
			if group.orders[kind] then
				KINDS[kind].tick(troops, group.orders[kind])
			end
		end
	end
end

---@return boolean whether watchFronts has something to do
function Groups:hasFronts()
	return table.any(self.groups, function(group)
		return group.orders.withdraw ~= nil
	end)
end

---To be called between the seconds, because an army that runs into a stronger one loses much of its worth in each.
function Groups:watchFronts()
	for _, name in ipairs(table.sortedKeys(self.groups)) do
		local group = self.groups[name]
		if group.orders.withdraw then
			self:prune(group)
			KINDS.withdraw.tick(self:getTroops(group), group.orders.withdraw)
		end
	end
end

---@param unitID UnitID
---@param unitDefID UnitDefID
---@param factoryID UnitID
function Groups:onProduced(unitID, unitDefID, factoryID)
	for _, name in ipairs(table.sortedKeys(self.groups)) do
		local group = self.groups[name]
		if table.contains(group.factoryIDs, factoryID) and UnitKinds.GetKind(unitDefID) == group.joinKind then
			self:add(group, unitID)
			return
		end
	end
end

---@param unitID UnitID
---@param damageID integer?
function Groups:onDestroyed(unitID, damageID)
	for _, name in ipairs(table.sortedKeys(self.groups)) do
		local group = self.groups[name]
		for _, kind in ipairs(SEQUENCE) do
			local onDestroyed = KINDS[kind].onDestroyed
			if onDestroyed and group.orders[kind] then
				onDestroyed(self:getTroops(group), group.orders[kind], unitID, damageID)
			end
		end
	end
end

---Notes an enemy that moves on the ground, so that a group can go after it when it stands outside the group's area.
---@private
---@param attackerID UnitID
function Groups:noteAttacker(attackerID)
	local x, _, z = Spring.GetUnitPosition(attackerID)
	if not x then
		return -- out of sight
	end
	local unitDefID = Spring.GetUnitDefID(attackerID)
	local unitType = unitDefID and Troops.GetDefType(unitDefID)
	local isMobile = unitType and unitType.isMobile and not unitType.canFly
	if isMobile or not unitType and not EnemyMemory.Get(self.teamID, attackerID) then
		self.calls[attackerID] = {
			name = unitType and unitType.name or "unknown",
			x = x,
			z = z,
			frame = Spring.GetGameFrame(),
			isShelling = true,
		}
	end
end

---To be called as the team when an enemy hits one of the team's units.
---@param unitID UnitID
---@param attackerID UnitID? nil when it is gone
function Groups:onHit(unitID, attackerID)
	if attackerID then
		self:noteAttacker(attackerID)
	end
	local unitDefID = Spring.GetUnitDefID(unitID)
	local unitType = unitDefID and Troops.GetDefType(unitDefID)
	if unitType and unitType.isMobile and UnitKinds.GetKind(unitDefID) == "builder" then
		local x, _, z = Spring.GetUnitPosition(unitID)
		self.calls[unitID] = { name = unitType.name, x = x, z = z, frame = Spring.GetGameFrame() }
	end
end

---Sends the nearest group that can help to each call.
---@private
function Groups:answerCalls()
	for _, unitID in ipairs(table.sortedKeys(self.calls)) do
		local call = self.calls[unitID]
		local nearest, nearestDistance
		for _, name in ipairs(table.sortedKeys(self.groups)) do
			local group = self.groups[name]
			local order = group.orders.defend
			local distance = order and Defend.GetDistanceTo(self:getTroops(group), order, call)
			if distance and (not nearest or distance < nearestDistance) then
				nearest, nearestDistance = order, distance
			end
		end
		if nearest then
			nearest.call = call
		end
	end
	self.calls = {}
end

---Whether the group sends the member somewhere again after a direct order.
---@param group McpGroup
---@param member McpGroupMember
---@return boolean
local function hasUseFor(group, member)
	return group.isScripted
		or not member.isReleased and table.any(POSTS, function(kind)
			return group.orders[kind] ~= nil
		end)
end

---To be called for each order that units get, so that they go together or go through with it when that was wanted.
---@param unitIDs UnitID[]
---@param order { commandID: integer?, params: number[]?, isQueued: boolean?, isTogether: boolean?, isCommitted: boolean? }
function Groups:onOrder(unitIDs, order)
	local frame = Spring.GetGameFrame()
	self.errands:add(unitIDs, order, frame)
	local isOnTarget = order.commandID == CMD.ATTACK and order.params[2] == nil
	self.pursuits:add(unitIDs, isOnTarget and order.params[1] or nil, order.isQueued, frame)
end

---Where an enemy was that the team has lost from sight.
---@param targetID any
---@return McpLastSeen?
function Groups:findLastSeen(targetID)
	return Pursuits.FindLast(self.teamID, targetID, self.callbacks.enemies)
end

---To be called once a second.
---@return { errand: McpErrand, unitIDs: UnitID[] }[] marches of the units that go somewhere together
function Groups:getMarches()
	return self.errands:refresh(function(unitID)
		return self:isOwnUnit(unitID)
	end, (Spring.GetGameFrame()))
end

---Whether the unit fights on where it is, or goes on to where it was sent, also when it only loses.
---@param unitID UnitID
---@return boolean
function Groups:standsFast(unitID)
	local group = self.groupByUnitID[unitID]
	local defend = group and group.orders.defend
	return self.errands:isCommitted(unitID)
		or defend ~= nil and defend.isStrict == true and Defend.isStandingBy(group.members[unitID])
end

---An order from the client or a person goes before what the group does by itself, until the unit has carried it out.
---@param unitIDs UnitID[]
---@param isByPerson boolean
---@return string[] interrupted names of the groups whose script or standing order has to do without some of them
function Groups:onDirectOrder(unitIDs, isByPerson)
	local interrupted = {}
	for _, unitID in ipairs(unitIDs) do
		local group = self.groupByUnitID[unitID]
		if group then
			local member = group.members[unitID]
			member.direct, member.heldBy = { isByPerson = isByPerson }, nil
			member.orderedFrame = Spring.GetGameFrame()
			if member.retreat then
				member.retreat = "overruled"
			end
			if member.withdraw then
				member.withdraw = "overruled"
			end
			if hasUseFor(group, member) then
				interrupted[group.name] = true
			end
		end
	end
	return table.sortedKeys(interrupted)
end

---@param unitIDs UnitID[]
---@return UnitID[]? evading those that run from enemies, and carry out orders only after that
function Groups:getEvading(unitIDs)
	local evading = table.filterArray(unitIDs, function(unitID)
		local group = self.groupByUnitID[unitID]
		return group ~= nil and group.members[unitID].evade ~= nil and not self.errands:isCommitted(unitID)
	end)
	return evading[1] and evading or nil
end

---@param unitID UnitID
---@return string? name of its group
function Groups:getName(unitID)
	local group = self.groupByUnitID[unitID]
	return group and group.name
end

---Whether a unit without orders is where its group wants it, or about to be sent there.
---@param unitID UnitID
---@return boolean
function Groups:isStandingBy(unitID)
	local group = self.groupByUnitID[unitID]
	if not group then
		return false
	end
	if group.isScripted then
		return true
	end
	for kind, order in pairs(group.orders) do
		if KINDS[kind].isStandingBy(group.members[unitID], order) then
			return true
		end
	end
	return false
end

---The members that an order to the whole group reaches: all but those that retreat or withdraw.
---@param name any
---@param withWithdrawing boolean? takes those that withdraw too
---@return UnitID[]? unitIDs
---@return integer|string retreatingOrErr
function Groups:getOrderable(name, withWithdrawing)
	local group = self.groups[name]
	if not group then
		return nil, getMissingText(name)
	end
	self:prune(group)
	local unitIDs, retreating, isWithdrawing = {}, 0, false
	for _, unitID in ipairs(table.sortedKeys(group.members)) do
		local member = group.members[unitID]
		local withdraws = member.withdraw == "away" and not withWithdrawing
		isWithdrawing = isWithdrawing or withdraws
		if member.retreat == "away" or withdraws then
			retreating = retreating + 1
		else
			unitIDs[#unitIDs + 1] = unitID
		end
	end
	if not unitIDs[1] then
		if isWithdrawing then
			return nil,
				name
					.. " withdraws from stronger enemies. To send it anyway, give commit or unit_ids, or cancel withdraw"
		end
		return nil,
			retreating > 0 and string.format("All %d units of %s are retreating", retreating, name) or string.format(
				"The group %s has no units",
				name
			)
	end
	return unitIDs, retreating
end

---The members that a script may command: all but those that retreat, withdraw, turn back from a gun, or carry out a direct order.
---@param name string
---@return UnitID[]
function Groups:getScripted(name)
	local unitIDs = {}
	local group = self.groups[name]
	if group then
		for _, unitID in ipairs(table.sortedKeys(group.members)) do
			local member = group.members[unitID]
			local isTurningBack = (member.heldBy or member.turnedBackFrame) and not self.callbacks.isIdle(unitID)
			local isLeaving = member.retreat or member.withdraw or member.evade or isTurningBack
			if self:isOwnUnit(unitID) and not isLeaving and not member.direct then
				unitIDs[#unitIDs + 1] = unitID
			end
		end
	end
	return unitIDs
end

---Whether the group has units, but all of them retreat, turn back or carry out direct orders. Scripts often end when they
---have no units left, so they should not see this.
---@param name string
---@return boolean
function Groups:isAway(name)
	local group = self.groups[name]
	return group ~= nil
		and table.any(group.members, function(member)
			return self:isOwnUnit(member.unitID)
		end)
		and not self:getScripted(name)[1]
end

---@param name any
---@return boolean canScript
---@return string? err
function Groups:canScript(name)
	local group = self.groups[name]
	if not group then
		return false, getMissingText(name)
	end
	for kind in pairs(group.orders) do
		if not BESIDE_SCRIPTS[kind] then
			return false, "A script takes the place of " .. kind .. ". Cancel that with set_group first"
		end
	end
	return true
end

---Units that wait in front of a gun move again when their script says so.
---@param unitIDs UnitID[] of a script's group
function Groups:onScriptOrder(unitIDs)
	for _, unitID in ipairs(unitIDs) do
		local member = self.groupByUnitID[unitID].members[unitID]
		member.heldBy, member.turnedBackFrame = nil, nil
	end
end

---@param name string
---@return boolean
function Groups:isScripted(name)
	local group = self.groups[name]
	return group ~= nil and group.isScripted == true
end

---@param unitID UnitID
---@return string? name of its group, if a script commands the unit
function Groups:getScriptGroup(unitID)
	local group = self.groupByUnitID[unitID]
	if group and group.isScripted and not group.members[unitID].direct then
		return group.name
	end
end

---Has all members take part again, as a new standing order does. To be called before a script's first step.
---@param name string
function Groups:callTogether(name)
	Troops.CallTogether(self:getTroops(self.groups[name]))
end

---@param name string
---@param isScripted boolean
function Groups:setScripted(name, isScripted)
	if self.groups[name] then
		self.groups[name].isScripted = isScripted
	end
end

--------------------------------------------------------------------------------
-- Methods ---------------------------------------------------------------------

---@param params table
---@param key string
---@return any[]? list empty when it was left out
---@return string? err
local function readList(params, key)
	local list = params[key]
	if list == nil then
		return {}
	elseif type(list) ~= "table" then
		return nil, key .. " must be a list"
	end
	return list
end

---@private
---@param group McpGroup
---@param params table
---@return { add: UnitID[], remove: any[], skipped: any[], factoryIDs: UnitID[]?, joinKind: string, cancel: string[], orders: table<string, table> }? changes
---@return string? err
function Groups:readChanges(group, params)
	local changes = { skipped = {}, orders = {}, joinKind = params.join_kind or group.joinKind }
	local lists = {}
	for _, key in ipairs({ "add", "remove", "join_from", "cancel" }) do
		local list, err = readList(params, key)
		if not list then
			return nil, err
		end
		lists[key] = list
	end
	changes.remove, changes.cancel = lists.remove, lists.cancel

	changes.add = {}
	for _, unitID in ipairs(lists.add) do
		local list = self:isOwnUnit(unitID) and changes.add or changes.skipped
		list[#list + 1] = unitID
	end
	if params.join_from ~= nil then
		for _, unitID in ipairs(lists.join_from) do
			if not self:isOwnUnit(unitID) or UnitKinds.GetKind(Spring.GetUnitDefID(unitID)) ~= "factory" then
				return nil, string.format("join_from: %s is not one of your factories", tostring(unitID))
			end
		end
		changes.factoryIDs = lists.join_from
	end
	if not JOIN_KINDS[changes.joinKind] then
		return nil, "join_kind must be combat or builder"
	end
	for _, kind in ipairs(lists.cancel) do
		if not KINDS[kind] then
			return nil, "cancel must hold any of: " .. table.concat(SEQUENCE, ", ")
		end
	end
	for _, kind in ipairs(SEQUENCE) do
		if params[kind] ~= nil then
			if type(params[kind]) ~= "table" then
				return nil, kind .. " must be an object"
			end
			local previous = not table.contains(lists.cancel, kind) and group.orders[kind] or nil
			local order, err = KINDS[kind].read(params[kind], self.teamID, previous)
			if not order then
				return nil, kind .. ": " .. err
			end
			changes.orders[kind] = order
		end
	end
	if group.isScripted then
		for kind in pairs(changes.orders) do
			if not BESIDE_SCRIPTS[kind] then
				return nil,
					"A script commands " .. group.name .. ", so it takes no " .. kind .. ". Use stop_script first"
			end
		end
	end
	local function isActive(kind)
		return changes.orders[kind] or (group.orders[kind] and not table.contains(lists.cancel, kind))
	end
	if #table.filterArray(POSTS, isActive) > 1 then
		return nil,
			"A group does only one of " .. table.concat(POSTS, ", ") .. ". Put the other in cancel, or make two groups"
	elseif isActive("stay_within") and table.any(POSTS, isActive) then
		return nil, "stay_within does not go with " .. table.concat(POSTS, ", ") .. ", which send the group elsewhere"
	end
	return changes
end

---@private
---@param group McpGroup
function Groups:disband(group)
	for unitID in pairs(table.copy(group.members)) do
		self:drop(unitID)
	end
	self.groups[group.name] = nil
end

---Changes nothing when it returns an error.
---@param params table
---@return table? result
---@return string? err
function Groups:set(params)
	local name = params.group
	if type(name) ~= "string" or name == "" or #name > MAX_NAME_LENGTH then
		return nil, "group must be a name of 1 to " .. MAX_NAME_LENGTH .. " characters"
	end
	local group = self.groups[name]
	if params.disband then
		if not group then
			return nil, getMissingText(name)
		end
		self:disband(group)
		return { group = name, disbanded = true }
	end

	local isNew = group == nil
	group = group
		or { name = name, members = {}, factoryIDs = {}, joinKind = "combat", orders = {}, isEmptyReported = false }
	local changes, err = self:readChanges(group, params)
	if not changes then
		return nil, err
	elseif isNew and not changes.add[1] and not (changes.factoryIDs and changes.factoryIDs[1]) then
		return nil, "A new group needs living units of yours in add, or factories in join_from"
	elseif isNew and table.count(self.groups) >= MAX_GROUPS then
		return nil, "You have " .. MAX_GROUPS .. " groups already; disband one"
	end

	self.groups[name] = group
	group.factoryIDs, group.joinKind = changes.factoryIDs or group.factoryIDs, changes.joinKind
	group.isEmptyReported = group.isEmptyReported and not group.factoryIDs[1]
	for _, unitID in ipairs(changes.remove) do
		if group.members[unitID] then
			self:drop(unitID)
		end
	end
	for _, unitID in ipairs(changes.add) do
		self:add(group, unitID)
	end
	if group.isScripted and changes.add[1] then
		self.callbacks.onReturned(name, changes.add)
	end
	local troops = self:getTroops(group)
	for _, kind in ipairs(changes.cancel) do
		if group.orders[kind] then
			KINDS[kind].stop(troops, group.orders[kind])
			group.orders[kind] = nil
		end
	end
	for kind, order in pairs(changes.orders) do
		group.orders[kind] = order
		KINDS[kind].start(troops, order)
	end
	local result = self:describe(group, false)
	result.skipped = changes.skipped[1] and changes.skipped or nil
	return result
end

---@param params table
---@return table? result
---@return string? err
function Groups:list(params)
	local name = params.group
	if name ~= nil then
		local group = self.groups[name]
		if not group then
			return nil, getMissingText(name)
		end
		return { groups = { self:describe(group, true) } }
	end
	local rows = {}
	for i, groupName in ipairs(table.sortedKeys(self.groups)) do
		rows[i] = self:describe(self.groups[groupName], false)
	end
	return { groups = rows }
end

return Groups
