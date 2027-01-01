-- Keeps an attack on a unit going while its target is out of sight. The engine drops such an order two seconds after the
-- target is lost. So a step goes in front of it: a move to where the target was last known, or for a building, which cannot
-- have left, shots at its place. The attack goes on once the target is found, and ends when it is not there.

local EnemyMemory = require("modules/mcp_bridge/enemy_memory")
local OrderMessage = require("modules/mcp_bridge/order_message")

local ARRIVE_FRAMES = 2 * Game.gameSpeed -- for an order to show up in the queue
local SHELL_FRAMES = 60 * Game.gameSpeed -- of shots at the place of a building, which nobody may see fall
local SAME_PLACE = 1 -- elmos; the engine rounds

---@class McpLastSeen where a target was when the team last knew
---@field x number
---@field z number
---@field frame integer
---@field isBuilding boolean

---@class McpPursuit
---@field targetID UnitID
---@field orderedFrame integer of the attack, or of the last step
---@field last McpLastSeen?
---@field shellFrame integer? since when the place of the building is in range
---@field step { commandID: integer, x: number, z: number }? what stands in front of the attack

---@class McpPursuits
---@field private teamID TeamID
---@field private byUnitID table<UnitID, McpPursuit[]>
local Pursuits = {}
Pursuits.__index = Pursuits

---@param teamID TeamID
---@return McpPursuits
function Pursuits.new(teamID)
	return setmetatable({ teamID = teamID, byUnitID = {} }, Pursuits)
end

---For a saved game.
---@return table<UnitID, McpPursuit[]>
function Pursuits:export()
	return self.byUnitID
end

---@param byUnitID table<UnitID, McpPursuit[]>? from export
function Pursuits:import(byUnitID)
	self.byUnitID = byUnitID or {}
end

---To be called as the team.
---@param teamID TeamID
---@param targetID any
---@param enemies McpEnemyGroups
---@return McpLastSeen? last nil when the team knows where the target is now, or nothing of it
function Pursuits.FindLast(teamID, targetID, enemies)
	if type(targetID) ~= "number" or Spring.GetUnitPosition(targetID) then
		return nil
	end
	local memory = EnemyMemory.Get(teamID, targetID)
	local last = memory or enemies:getLast(targetID)
	return last and { x = last.x, z = last.z, frame = last.frame, isBuilding = memory ~= nil } or nil
end

---To be called for every order that is given to units. One that is not queued ends the earlier pursuits.
---@param unitIDs UnitID[]
---@param targetID UnitID? of an attack
---@param isQueued boolean?
---@param frame integer
function Pursuits:add(unitIDs, targetID, isQueued, frame)
	for _, unitID in ipairs(unitIDs) do
		if not isQueued then
			self.byUnitID[unitID] = nil
		end
		if targetID then
			self.byUnitID[unitID] = self.byUnitID[unitID] or {}
			table.insert(self.byUnitID[unitID], { targetID = targetID, orderedFrame = frame })
		end
	end
end

---@private
---@param unitID UnitID
---@param commandID integer
---@param params number[]
---@param options string[]
function Pursuits:send(unitID, commandID, params, options)
	Spring.SendLuaRulesMsg(OrderMessage.Encode({
		teamID = self.teamID,
		unitIDs = { unitID },
		commandID = commandID,
		params = params,
		options = options,
	}))
end

---@param pursuit McpPursuit
---@param command Command?
---@return boolean
local function isStep(pursuit, command)
	local step = pursuit.step
	return step ~= nil
		and command ~= nil
		and command.id == step.commandID
		and command.params[3] ~= nil
		and math.abs(command.params[1] - step.x) <= SAME_PLACE
		and math.abs(command.params[3] - step.z) <= SAME_PLACE
end

---@param pursuit McpPursuit
---@param command Command?
---@return boolean
local function isAttack(pursuit, command)
	return command ~= nil
		and command.id == CMD.ATTACK
		and command.params[2] == nil
		and command.params[1] == pursuit.targetID
end

---Whether the unit has shot at the building's place for so long that it need not go on.
---@param unitID UnitID
---@param pursuit McpPursuit
---@param frame integer
---@return boolean
local function hasShelled(unitID, pursuit, frame)
	local step = pursuit.step
	if not step or step.commandID ~= CMD.ATTACK then
		return false
	elseif not pursuit.shellFrame then
		local x, _, z = Spring.GetUnitPosition(unitID)
		local range = UnitDefs[Spring.GetUnitDefID(unitID)].maxWeaponRange or 0
		if math.distance2dSquared(x, z, step.x, step.z) <= range * range then
			pursuit.shellFrame = frame
		end
	end
	return pursuit.shellFrame ~= nil and frame - pursuit.shellFrame >= SHELL_FRAMES
end

---@private
---@param unitID UnitID
---@param pursuit McpPursuit
---@param enemies McpEnemyGroups
---@param frame integer
---@return boolean goesOn
function Pursuits:follow(unitID, pursuit, enemies, frame)
	local commands = Spring.GetUnitCommands(unitID, -1) or {}
	local current = commands[1]
	local isArriving = frame - pursuit.orderedFrame < ARRIVE_FRAMES
	local x, _, z = Spring.GetUnitPosition(pursuit.targetID)
	local found = x and { x = x, z = z, frame = frame, isBuilding = false } or nil
	local last = found or Pursuits.FindLast(self.teamID, pursuit.targetID, enemies)
	if last or pursuit.last and pursuit.last.isBuilding then
		pursuit.last = last -- nothing is left of a building that was seen to be gone
	end
	if isStep(pursuit, current) then
		-- a building that is no longer remembered was seen to be gone
		if found or pursuit.step.commandID == CMD.ATTACK and not last then
			self:send(unitID, CMD.REMOVE, { current.tag }, {})
			pursuit.step, pursuit.shellFrame, pursuit.orderedFrame = nil, nil, frame
		elseif hasShelled(unitID, pursuit, frame) then
			local following = commands[2]
			local tags = { current.tag, isAttack(pursuit, following) and following.tag or nil }
			self:send(unitID, CMD.REMOVE, tags, {})
			return false
		end
		return true
	elseif not isAttack(pursuit, current) then
		return isArriving or table.any(commands, function(command)
			return isAttack(pursuit, command)
		end)
	elseif found then
		pursuit.step = nil
		return true
	elseif isArriving and pursuit.step then
		return true
	end
	local canMove = (UnitDefs[Spring.GetUnitDefID(unitID)].speed or 0) > 0
	last = pursuit.last
	if pursuit.step or not last or not last.isBuilding and not canMove then
		self:send(unitID, CMD.REMOVE, { current.tag }, {}) -- it was there, and the target was not
		return false
	end
	local commandID = last.isBuilding and CMD.ATTACK or CMD.MOVE
	local place = { last.x, Spring.GetGroundHeight(last.x, last.z), last.z }
	self:send(unitID, CMD.INSERT, { 0, commandID, CMD.OPT_META, place[1], place[2], place[3] }, { "alt" })
	pursuit.step, pursuit.orderedFrame = { commandID = commandID, x = last.x, z = last.z }, frame
	return true
end

---To be called as the team, once a second.
---@param isOwn fun(unitID: UnitID): boolean
---@param enemies McpEnemyGroups
---@param frame integer
function Pursuits:tick(isOwn, enemies, frame)
	for _, unitID in ipairs(table.sortedKeys(self.byUnitID)) do
		local pursuits = isOwn(unitID)
				and table.filterArray(self.byUnitID[unitID], function(pursuit)
					return self:follow(unitID, pursuit, enemies, frame)
				end)
			or {}
		self.byUnitID[unitID] = pursuits[1] and pursuits or nil
	end
end

return Pursuits
