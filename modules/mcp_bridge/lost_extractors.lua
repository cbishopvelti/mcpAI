-- The extractors that a team lost and has not put up again. A player sees the gap on the map; an LLM has to be told.

local BuildPlaces = require("modules/mcp_bridge/build_places")
local EnemyMemory = require("modules/mcp_bridge/enemy_memory")
local GameFacts = require("modules/mcp_bridge/game_facts")

local MAX_KEPT = 20 -- the latest ones

---@class McpLostExtractors
---@field private teamID TeamID
---@field private places { x: number, z: number }[] the latest last
local LostExtractors = {}
LostExtractors.__index = LostExtractors

---@param teamID TeamID
---@param kept { x: number, z: number }[]? from export
---@return McpLostExtractors
function LostExtractors.new(teamID, kept)
	return setmetatable({ teamID = teamID, places = kept or {} }, LostExtractors)
end

---For a saved game.
---@return { x: number, z: number }[]
function LostExtractors:export()
	return self.places
end

---To be called while the unit can still be asked for.
---@param unitID UnitID one of the team's own that was destroyed
---@param unitDefID UnitDefID
function LostExtractors:onLoss(unitID, unitDefID)
	if not GameFacts.IsExtractor(UnitDefs[unitDefID]) or Spring.GetUnitIsBeingBuilt(unitID) then
		return
	end
	local x, _, z = Spring.GetUnitPosition(unitID)
	for i, place in ipairs(self.places) do
		if place.x == x and place.z == z then
			table.remove(self.places, i)
			break
		end
	end
	self.places[#self.places + 1] = { x = x, z = z }
	if #self.places > MAX_KEPT then
		table.remove(self.places, 1)
	end
end

---To be called as the team.
---@return table<"free"|"enemy", integer[][]> places by who has them now, without those that a builder is to fill
function LostExtractors:describe()
	local lost = {}
	if not self.places[1] then
		return lost
	end
	local queued = BuildPlaces.GetTeamBuildSites(self.teamID)
	local memories = EnemyMemory.GetUnseen(self.teamID)
	for i = #self.places, 1, -1 do
		local place = self.places[i]
		local occupantID = BuildPlaces.GetSpotOccupant(place, true)
		local isOurs = occupantID and Spring.AreTeamsAllied(self.teamID, Spring.GetUnitTeam(occupantID))
		if isOurs and not Spring.GetUnitIsBeingBuilt(occupantID) then
			table.remove(self.places, i)
		elseif not isOurs and not BuildPlaces.FindClaim(place, true, queued) then
			local isEnemy = occupantID or BuildPlaces.IsRemembered(memories, place, true)
			local holder = isEnemy and "enemy" or "free"
			lost[holder] = lost[holder] or {}
			table.insert(lost[holder], { math.floor(place.x + 0.5), math.floor(place.z + 0.5) })
		end
	end
	return lost
end

return LostExtractors
