-- The enemy buildings that a team saw and cannot see now, as a player remembers them. The engine draws those as ghosts,
-- but tells Lua nothing of them.

---@class McpMemory
---@field unitID UnitID
---@field defID UnitDefID as the team saw it, which for a decoy is another than the true one
---@field x number
---@field y number
---@field z number
---@field frame integer when the team last saw it

-- in GG because every file that includes this one gets its own copy
---@type table<TeamID, table<UnitID, McpMemory>>
local memories = table.ensureTable(GG, "mcpEnemyMemory")

local EnemyMemory = {}

---To be called as the team, for an enemy in its sight.
---@param teamID TeamID
---@param unitID UnitID
function EnemyMemory.See(teamID, unitID)
	local unitDefID = Spring.GetUnitDefID(unitID)
	local x, y, z = Spring.GetUnitPosition(unitID)
	if unitDefID and x and (UnitDefs[unitDefID].speed or 0) == 0 then
		table.ensureTable(memories, teamID)[unitID] =
			{ unitID = unitID, defID = unitDefID, x = x, y = y, z = z, frame = Spring.GetGameFrame() }
	end
end

---@param teamID TeamID
---@param unitID UnitID
function EnemyMemory.Forget(teamID, unitID)
	if memories[teamID] then
		memories[teamID][unitID] = nil
	end
end

---Whether the building still stands, which is more than the team may know.
---@param teamID TeamID
---@param memory McpMemory
---@return boolean
local function stands(teamID, memory)
	local unitTeamID = Spring.GetUnitTeam(memory.unitID)
	if not unitTeamID or Spring.AreTeamsAllied(unitTeamID, teamID) or Spring.GetUnitIsDead(memory.unitID) then
		return false
	end
	-- another unit may have the ID by now
	local x, _, z = Spring.GetUnitPosition(memory.unitID)
	return x == memory.x and z == memory.z
end

---Brings the memory up to date with what the team sees. To be called with sight of everything, not as the team.
---@param teamID TeamID
---@param allyTeamID AllyteamID
---@param frame integer
function EnemyMemory.Refresh(teamID, allyTeamID, frame)
	for unitID, memory in pairs(memories[teamID] or {}) do
		-- a building that fell out of sight stays, until the team sees that its place is empty
		if stands(teamID, memory) then
			if Spring.IsUnitInLos(unitID, allyTeamID) then
				memory.frame = frame
			end
		elseif Spring.IsPosInLos(memory.x, memory.y, memory.z, allyTeamID) then
			memories[teamID][unitID] = nil
		end
	end
end

---To be called as the team.
---@param teamID TeamID
---@return McpMemory[] unseen by unit ID; leaves out what the team sees now, also on radar
function EnemyMemory.GetUnseen(teamID)
	local unseen = {}
	for unitID, memory in pairs(memories[teamID] or {}) do
		local x, _, z = Spring.GetUnitPosition(unitID)
		if x ~= memory.x or z ~= memory.z then
			unseen[#unseen + 1] = memory
		end
	end
	table.sort(unseen, function(a, b)
		return a.unitID < b.unitID
	end)
	return unseen
end

---@param teamID TeamID
---@return McpMemory[] all by unit ID, also those that the team sees now
function EnemyMemory.GetAll(teamID)
	local all = {}
	for _, memory in pairs(memories[teamID] or {}) do
		all[#all + 1] = memory
	end
	table.sort(all, function(a, b)
		return a.unitID < b.unitID
	end)
	return all
end

---@param teamID TeamID
---@param unitID UnitID
---@return McpMemory?
function EnemyMemory.Get(teamID, unitID)
	return memories[teamID] and memories[teamID][unitID]
end

---For a saved game.
---@param teamID TeamID
---@return table<UnitID, McpMemory>
function EnemyMemory.Export(teamID)
	return memories[teamID] or {}
end

---@param teamID TeamID
---@param kept table<UnitID, McpMemory> from Export
function EnemyMemory.Import(teamID, kept)
	memories[teamID] = kept
end

return EnemyMemory
