-- Follows missiles from launch to end, to tell teams what a player would see and hear of them. Synced code reports
-- each flight, because the engine tells unsynced code nothing of projectiles.

local Missiles = require("modules/mcp_bridge/missiles")

local INTERCEPTED_ABOVE = 200 -- elmos over the ground; a missile that lands ends lower
local KILLS_FRAMES = Game.gameSpeed -- the blast goes on killing for a moment

---@class McpKill
---@field name string
---@field x number
---@field z number
---@field seenBy table<AllyteamID, boolean>

---@class McpFlight
---@field teamID TeamID
---@field ownerID UnitID
---@field name string of the unit that launched it
---@field weaponDefID WeaponDefID
---@field isNuke boolean
---@field targetX number?
---@field targetZ number?
---@field kills McpKill[]
---@field ended { frame: integer, x: number, y: number, z: number, isIntercepted: boolean }?

---@class McpFlights
---@field private flights table<ProjectileID, McpFlight>
local Flights = {}
Flights.__index = Flights

---@return McpFlights
function Flights.new()
	return setmetatable({ flights = {} }, Flights)
end

---@param projectileID ProjectileID
---@param ownerID UnitID
---@param ownerDefID UnitDefID
---@param teamID TeamID
---@param targetX number?
---@param targetZ number?
---@return McpFlight
function Flights:start(projectileID, ownerID, ownerDefID, teamID, targetX, targetZ)
	local missile = Missiles.Get(ownerDefID) --[[@as McpMissile]]
	local flight = {
		teamID = teamID,
		ownerID = ownerID,
		name = UnitDefs[ownerDefID].name,
		weaponDefID = missile.weaponDefID,
		isNuke = missile.isNuke,
		targetX = targetX and math.floor(targetX),
		targetZ = targetZ and math.floor(targetZ),
		kills = {},
	}
	self.flights[projectileID] = flight
	return flight
end

---@param projectileID ProjectileID
---@param x number
---@param y number
---@param z number
---@param frame integer
function Flights:finish(projectileID, x, y, z, frame)
	local flight = self.flights[projectileID]
	if flight then
		local height = y - math.max(Spring.GetGroundHeight(x, z), 0)
		flight.ended = {
			frame = frame,
			x = math.floor(x),
			y = y,
			z = math.floor(z),
			isIntercepted = flight.isNuke and height > INTERCEPTED_ABOVE,
		}
	end
end

---@param weaponDefID WeaponDefID
---@param teamID TeamID
---@return boolean isFlying whether the team has such a missile on its way, or just had
function Flights:isOf(weaponDefID, teamID)
	for _, flight in pairs(self.flights) do
		if flight.weaponDefID == weaponDefID and flight.teamID == teamID then
			return true
		end
	end
	return false
end

---@param weaponDefID WeaponDefID
---@param attackerTeam TeamID
---@param kill McpKill
function Flights:addKill(weaponDefID, attackerTeam, kill)
	local nearest, nearestDistance
	for _, flight in pairs(self.flights) do
		if flight.weaponDefID == weaponDefID and flight.teamID == attackerTeam then
			local x = flight.ended and flight.ended.x or flight.targetX or kill.x
			local z = flight.ended and flight.ended.z or flight.targetZ or kill.z
			local distance = math.distance2dSquared(x, z, kill.x, kill.z)
			if not nearest or distance < nearestDistance then
				nearest, nearestDistance = flight, distance
			end
		end
	end
	if nearest then
		nearest.kills[#nearest.kills + 1] = kill
	end
end

---@param frame integer
---@return McpFlight[] flights that are over, each given once
function Flights:takeEnded(frame)
	local over = {}
	for projectileID, flight in pairs(self.flights) do
		if flight.ended and frame - flight.ended.frame >= KILLS_FRAMES then
			over[#over + 1] = flight
			self.flights[projectileID] = nil
		end
	end
	table.sort(over, function(a, b)
		return a.ended.frame < b.ended.frame
	end)
	return over
end

---@param flight McpFlight
---@param allyTeamID AllyteamID
---@return table<string, integer>? counts by unit type of what the ally team saw it destroy, nil for nothing
function Flights.CountKills(flight, allyTeamID)
	local counts
	for _, kill in ipairs(flight.kills) do
		if kill.seenBy[allyTeamID] then
			counts = counts or {}
			counts[kill.name] = (counts[kill.name] or 0) + 1
		end
	end
	return counts
end

return Flights
