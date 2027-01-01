-- Has units that go somewhere together arrive together: all go as fast as the slowest of them, those ahead of the others
-- slower still, and those behind as fast as they can. Once one of them has an enemy in reach, each fights at its own speed.

local EnemyGroups = require("modules/mcp_bridge/enemy_groups")
local OrderMessage = require("modules/mcp_bridge/order_message")
local Troops = require("modules/mcp_bridge/standing_orders/troops")
local unitKinds = require("modules/mcp_bridge/unit_kinds")

local COMMAND = 38825 -- WANTED_SPEED in both games, but here it is between the two halves of the gadget only
local GAME_SPEED = Game.gameSpeed
local STRAGGLER_DISTANCE = 1500 -- elmos from the middle, from where the others do not wait
local AHEAD_FACTOR = 0.5
local SPREAD_SHARE = 0.5 -- of the room that the units take when they gather, by which one may be ahead or behind
local ENGAGE_MARGIN = 200 -- elmos beyond the range of a unit
local ENGAGED_FRAMES = 4 * GAME_SPEED -- since a unit last had an enemy in reach
local MIN_MOVING = 0.1 -- elmos per frame, below which a unit has no direction

local APPLY_FRAMES = 5 -- because the engine forgets the limit with each new order
local EXPIRE_FRAMES = 5 * GAME_SPEED -- so that nobody stays slow when the client is gone

---@class McpPace
---@field private teamID TeamID
---@field private limited table<UnitID, true>
local Pace = { COMMAND = COMMAND }
Pace.__index = Pace

---@param teamID TeamID
---@return McpPace
function Pace.new(teamID)
	return setmetatable({ teamID = teamID, limited = {} }, Pace)
end

---@param values number[]
---@return number
local function getMedian(values)
	table.sort(values)
	return values[math.ceil(#values / 2)]
end

---@class McpMarcher
---@field unitID UnitID
---@field x number
---@field z number
---@field speed number elmos per second at most
---@field range number

---Those that are close enough to go together. Aircraft go ahead, because they can't go as slowly.
---@param unitIDs UnitID[]
---@return McpMarcher[]
local function getColumn(unitIDs)
	local marchers, allX, allZ = {}, {}, {} ---@type McpMarcher[], number[], number[]
	for _, unitID in ipairs(unitIDs) do
		local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
		if (unitDef.speed or 0) > 0 and not unitDef.canFly and not Spring.GetUnitTransporter(unitID) then
			local x, _, z = Spring.GetUnitPosition(unitID)
			local range = unitKinds.GetSurfaceRange(unitDef)
			marchers[#marchers + 1] = { unitID = unitID, x = x, z = z, speed = unitDef.speed, range = range }
			allX[#allX + 1], allZ[#allZ + 1] = x, z
		end
	end
	if not marchers[1] then
		return marchers
	end
	local middleX, middleZ = getMedian(allX), getMedian(allZ)
	return table.filterArray(marchers, function(marcher)
		return math.distance2dSquared(marcher.x, marcher.z, middleX, middleZ) <= STRAGGLER_DISTANCE ^ 2
	end)
end

---@param column McpMarcher[]
---@param contacts McpContact[]
---@return boolean
local function isEngaged(column, contacts)
	return table.any(contacts, function(contact)
		local unitDef = UnitDefs[contact.defID]
		local isThreat = EnemyGroups.IsMoving(contact)
		if unitDef then
			isThreat = not unitDef.canFly and unitKinds.GetSurfaceRange(unitDef) > 0
		end
		return isThreat
			and table.any(column, function(marcher)
				return marcher.range > 0
					and math.distance2dSquared(marcher.x, marcher.z, contact.x, contact.z)
						<= (marcher.range + ENGAGE_MARGIN) ^ 2
			end)
	end)
end

---@param column McpMarcher[]
---@return table<UnitID, number> speeds in elmos per second, without those that need not go slower than they can
local function getSpeeds(column)
	local slowest, sumX, sumZ = math.huge, 0, 0
	for _, marcher in ipairs(column) do
		slowest = math.min(slowest, marcher.speed)
		sumX, sumZ = sumX + marcher.x, sumZ + marcher.z
	end
	local middleX, middleZ = sumX / #column, sumZ / #column
	local spread = Troops.GetCrowdRadius(#column) * SPREAD_SHARE
	local speeds = {}
	for _, marcher in ipairs(column) do
		-- the way may wind, so that the distance to its end says little of who is ahead
		local speedX, _, speedZ = Spring.GetUnitVelocity(marcher.unitID)
		local speed = math.sqrt(speedX * speedX + speedZ * speedZ)
		local lead = speed >= MIN_MOVING and ((marcher.x - middleX) * speedX + (marcher.z - middleZ) * speedZ) / speed
			or 0
		local wanted = slowest
		if lead > spread then
			wanted = slowest * AHEAD_FACTOR
		elseif lead < -spread then
			wanted = marcher.speed
		end
		if wanted < marcher.speed then
			speeds[marcher.unitID] = wanted
		end
	end
	return speeds
end

---@private
---@param unitIDs UnitID[]
---@param speed number elmos per second, 0 for no limit
function Pace:send(unitIDs, speed)
	Spring.SendLuaRulesMsg(OrderMessage.Encode({
		teamID = self.teamID,
		unitIDs = unitIDs,
		commandID = COMMAND,
		params = { speed },
		options = {},
	}))
end

---To be called once a second, as the team. For unsynced code.
---@param marches { errand: McpErrand, unitIDs: UnitID[] }[]
---@param contacts McpContact[]
---@param frame integer
function Pace:keep(marches, contacts, frame)
	local limited, unitIDsBySpeed = {}, {}
	for _, march in ipairs(marches) do
		local column, errand = getColumn(march.unitIDs), march.errand
		if isEngaged(column, contacts) then
			errand.engagedFrame = frame
		end
		if column[2] and frame - (errand.engagedFrame or -math.huge) >= ENGAGED_FRAMES then
			for unitID, speed in pairs(getSpeeds(column)) do
				limited[unitID] = true
				unitIDsBySpeed[speed] = unitIDsBySpeed[speed] or {}
				table.insert(unitIDsBySpeed[speed], unitID)
			end
		end
	end
	local released = {}
	for _, unitID in ipairs(table.sortedKeys(self.limited)) do
		if not limited[unitID] and Spring.GetUnitTeam(unitID) == self.teamID then
			released[#released + 1] = unitID
		end
	end
	self.limited = limited
	if released[1] then
		self:send(released, 0)
	end
	for _, speed in ipairs(table.sortedKeys(unitIDsBySpeed)) do
		table.sort(unitIDsBySpeed[speed])
		self:send(unitIDsBySpeed[speed], speed)
	end
end

--------------------------------------------------------------------------------
-- For synced code -------------------------------------------------------------

---@class McpSpeedLimits
---@field private limits table<UnitID, { speed: number, untilFrame: integer }>
local Limits = {}
Limits.__index = Limits

---@return McpSpeedLimits
function Pace.NewLimits()
	return setmetatable({ limits = {} }, Limits)
end

---@param unitID UnitID
---@param speed number? elmos per second; nil for as fast as it can
local function setWantedSpeed(unitID, speed)
	-- a unit that something else moves, such as a transport or a script, has other data
	local moveType = not Spring.MoveCtrl.IsEnabled(unitID) and Spring.GetUnitMoveTypeData(unitID)
	if moveType and moveType.name == "ground" then
		Spring.MoveCtrl.SetGroundMoveTypeData(unitID, "maxWantedSpeed", speed or moveType.maxSpeed)
	end
end

---@param unitIDs UnitID[]
---@param speed number elmos per second, 0 for no limit
---@param frame integer
function Limits:set(unitIDs, speed, frame)
	for _, unitID in ipairs(unitIDs) do
		if speed > 0 then
			self.limits[unitID] = { speed = speed, untilFrame = frame + EXPIRE_FRAMES }
			setWantedSpeed(unitID, speed)
		elseif self.limits[unitID] then
			self.limits[unitID] = nil
			setWantedSpeed(unitID)
		end
	end
end

---@param frame integer
function Limits:apply(frame)
	if frame % APPLY_FRAMES ~= 0 then
		return
	end
	for unitID, limit in pairs(self.limits) do
		if not Spring.ValidUnitID(unitID) or Spring.GetUnitIsDead(unitID) then
			self.limits[unitID] = nil
		elseif frame >= limit.untilFrame then
			self.limits[unitID] = nil
			setWantedSpeed(unitID)
		else
			setWantedSpeed(unitID, limit.speed)
		end
	end
end

return Pace
