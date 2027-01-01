-- Follows the enemies that a team sees or has on radar, to tell where their armies are and which way they go. The engine
-- gives no speed for an enemy that is only on radar, so that comes from where each was some seconds before.
-- It also remembers the armies that the team saw and then lost, as a player would. EnemyMemory has the buildings.

local areas = require("modules/mcp_bridge/areas")
local gameFacts = require("modules/mcp_bridge/game_facts")
local unitKinds = require("modules/mcp_bridge/unit_kinds")

local SAMPLE_FRAMES = 5 * Game.gameSpeed -- a movement is measured over one to two of these
local FORGET_FRAMES = 15 * Game.gameSpeed -- after which an enemy that comes back counts as a new one
local MIN_SPEED = 15 -- elmos per second; places on radar are off by some, so a slower one may be standing
local MAX_GROUPS = 8
local REMEMBER_FRAMES = 300 * Game.gameSpeed
local MAX_REMEMBERED_GROUPS = 5
local PLACE_STEP = 50 -- elmos
local HEADINGS = { "E", "SE", "S", "SW", "W", "NW", "N", "NE" }
local UNKNOWN_UNIT = "unknown"

---@class McpContact an enemy, as the team knows it
---@field unitID UnitID
---@field defID UnitDefID? nil while it is only a dot on radar
---@field x number
---@field z number
---@field speedX number? elmos per second, nil until it has been followed for some seconds
---@field speedZ number?
---@field seenFrame integer
---@field private sampleFrame integer
---@field private recent { x: number, z: number, frame: integer }
---@field private past { x: number, z: number, frame: integer }?

---@class McpRememberedTroop an enemy unit that was seen, as the team last saw it
---@field unitID UnitID
---@field defID UnitDefID
---@field x number
---@field z number
---@field speedX number?
---@field speedZ number?
---@field frame integer

---@class McpEnemyGroups
---@field private teamID TeamID
---@field private remembered table<UnitID, McpRememberedTroop> also those that the team sees now
---@field private lookFrame integer
---@field private contacts table<UnitID, McpContact>
---@field private visible McpContact[] by unit ID
local EnemyGroups = {}
EnemyGroups.__index = EnemyGroups

---@param teamID TeamID
---@return McpEnemyGroups
function EnemyGroups.new(teamID)
	return setmetatable({ teamID = teamID, contacts = {}, visible = {}, remembered = {}, lookFrame = 0 }, EnemyGroups)
end

---For a saved game, or the next client.
---@return table<UnitID, McpRememberedTroop>
function EnemyGroups:export()
	return self.remembered
end

---@param remembered table<UnitID, McpRememberedTroop> from export
function EnemyGroups:import(remembered)
	self.remembered = remembered
end

---@param contact McpContact
---@param frame integer
local function measure(contact, frame)
	if frame - contact.recent.frame >= SAMPLE_FRAMES then
		contact.past, contact.recent = contact.recent, { x = contact.x, z = contact.z, frame = frame }
	end
	local past = contact.past
	if past then
		local seconds = (frame - past.frame) / Game.gameSpeed
		contact.speedX, contact.speedZ = (contact.x - past.x) / seconds, (contact.z - past.z) / seconds
	end
end

---@param contact McpContact
---@return boolean
function EnemyGroups.IsMoving(contact)
	return contact.speedX ~= nil and contact.speedX ^ 2 + contact.speedZ ^ 2 >= MIN_SPEED ^ 2
end

---Whether it belongs to an army: an armed unit that can move, or a dot on radar that does, which is no building then.
---@param contact McpContact
---@return boolean
local function isTroop(contact)
	if not contact.defID then
		return EnemyGroups.IsMoving(contact)
	end
	local unitDef = UnitDefs[contact.defID]
	local isArmed = unitKinds.GetKind(contact.defID) == "combat" or gameFacts.IsCommander(unitDef)
	return isArmed and (unitDef.speed or 0) > 0 and (unitDef.maxWeaponRange or 0) > 0
end

---@private
---@param contact McpContact
---@param frame integer
function EnemyGroups:remember(contact, frame)
	if contact.defID and isTroop(contact) then
		self.remembered[contact.unitID] = {
			unitID = contact.unitID,
			defID = contact.defID,
			x = contact.x,
			z = contact.z,
			speedX = contact.speedX,
			speedZ = contact.speedZ,
			frame = frame,
		}
	end
end

---Where the team last saw the unit, or had it on radar.
---@param unitID UnitID
---@return { x: number, z: number, frame: integer }?
function EnemyGroups:getLast(unitID)
	local contact = self.contacts[unitID]
	return contact and { x = contact.x, z = contact.z, frame = contact.seenFrame } or self.remembered[unitID]
end

---To be called when the team has seen it die.
---@param unitID UnitID
function EnemyGroups:forget(unitID)
	self.remembered[unitID] = nil
	self.contacts[unitID] = nil
end

---The units that the team saw in the last minutes, and does not see or know from its radar now. Nothing here tells when one
---of them dies out of sight, or that a dot on radar is one of them.
---@return McpRememberedTroop[] by unit ID
function EnemyGroups:getRemembered()
	local troops = {}
	for _, troop in pairs(self.remembered) do
		if troop.frame < self.lookFrame then
			troops[#troops + 1] = troop
		end
	end
	table.sort(troops, function(a, b)
		return a.unitID < b.unitID
	end)
	return troops
end

---To be called as the team, at least once a second.
---@param frame integer
function EnemyGroups:look(frame)
	self.visible, self.lookFrame = {}, frame
	local gaiaTeamID = Spring.GetGaiaTeamID()
	for _, unitID in ipairs(Spring.GetAllUnits()) do
		local unitTeamID = Spring.GetUnitTeam(unitID)
		if unitTeamID and unitTeamID ~= gaiaTeamID and not Spring.AreTeamsAllied(unitTeamID, self.teamID) then
			local x, _, z = Spring.GetUnitPosition(unitID)
			if x then
				local contact = self.contacts[unitID]
				if not contact or frame - contact.seenFrame > FORGET_FRAMES then
					contact = { unitID = unitID, recent = { x = x, z = z, frame = frame } }
					self.contacts[unitID] = contact
				end
				contact.defID = Spring.GetUnitDefID(unitID)
				contact.x, contact.z, contact.seenFrame = x, z, frame
				measure(contact, frame)
				self:remember(contact, frame)
				self.visible[#self.visible + 1] = contact
			end
		end
	end
	for unitID, contact in pairs(self.contacts) do
		if frame - contact.seenFrame > FORGET_FRAMES then
			self.contacts[unitID] = nil
		end
	end
	for unitID, troop in pairs(self.remembered) do
		if frame - troop.frame > REMEMBER_FRAMES then
			self.remembered[unitID] = nil
		end
	end
	table.sort(self.visible, function(a, b)
		return a.unitID < b.unitID
	end)
end

---@return McpContact[] those of the last look
function EnemyGroups:getVisible()
	return self.visible
end

---@param speedX number
---@param speedZ number
---@return string
local function getHeading(speedX, speedZ)
	-- z grows to the south
	local eighths = math.floor(math.atan2(speedZ, speedX) / (math.pi / 4) + 0.5)
	return HEADINGS[eighths % 8 + 1]
end

---@param value number
---@return integer
local function toPlace(value)
	return math.floor(value / PLACE_STEP + 0.5) * PLACE_STEP
end

---@param members (McpContact|McpRememberedTroop)[]
---@return table
local function describeGroup(members)
	local x, z, metal = 0.0, 0.0, 0.0
	local speedX, speedZ, followed = 0.0, 0.0, 0
	local units = {}
	for _, contact in ipairs(members) do
		local unitDef = UnitDefs[contact.defID]
		local name = unitDef and unitDef.name or UNKNOWN_UNIT
		units[name] = (units[name] or 0) + 1
		metal = metal + (unitDef and unitDef.metalCost or 0)
		x, z = x + contact.x, z + contact.z
		if contact.speedX then
			speedX, speedZ, followed = speedX + contact.speedX, speedZ + contact.speedZ, followed + 1
		end
	end
	local group =
		{ x = toPlace(x / #members), z = toPlace(z / #members), units = units, metal = math.floor(metal + 0.5) }
	if followed > 0 then
		speedX, speedZ = speedX / followed, speedZ / followed
		local speed = math.sqrt(speedX ^ 2 + speedZ ^ 2)
		if speed >= MIN_SPEED then
			group.heading, group.speed = getHeading(speedX, speedZ), math.floor(speed / 5 + 0.5) * 5
		end
	end
	return group
end

---@param troops (McpContact|McpRememberedTroop)[]
---@param limit integer
---@return table[] groups the strongest first
local function describeGroups(troops, limit)
	local groups = {}
	for i, members in ipairs(areas.Gather(troops)) do
		groups[i] = describeGroup(members)
		groups[i].size = #members
		for _, member in ipairs(members) do
			if member.frame then
				groups[i].last_seen = math.max(groups[i].last_seen or 0, math.floor(member.frame / Game.gameSpeed))
			end
		end
	end
	table.sort(groups, function(a, b)
		if a.metal ~= b.metal then
			return a.metal > b.metal
		elseif a.size ~= b.size then
			return a.size > b.size
		end
		return a.x < b.x or (a.x == b.x and a.z < b.z)
	end)
	for i = #groups, 1, -1 do
		groups[i].size = nil
		if i > limit then
			groups[i] = nil
		end
	end
	return groups
end

---@return table[] groups the strongest first
function EnemyGroups:describe()
	return describeGroups(table.filterArray(self.visible, isTroop), MAX_GROUPS)
end

---@return table[] groups of those that are out of sight, with where, when and on which way they were last seen
function EnemyGroups:describeRemembered()
	return describeGroups(self:getRemembered(), MAX_REMEMBERED_GROUPS)
end

return EnemyGroups
