-- What a player can tell of an enemy that hits a unit from out of sight: where the shots come from, roughly, what they are, and that
-- the shooter stands beyond what the team sees there.

local DIRECTIONS = { [0] = "E", "SE", "S", "SW", "W", "NW", "N", "NE" }
local SECTOR = math.pi / 4
local RAYS = 5 -- across a sector
local STEP = 50 -- elmos
local MAX_RANGE = 6000

-- What the shot looks like, by the engine's type of the weapon
local WEAPONS = {
	AircraftBomb = "bomb",
	BeamLaser = "laser",
	Cannon = "plasma",
	DGun = "disintegrator",
	EmgCannon = "gun",
	Flame = "flame",
	LaserCannon = "laser",
	LightningCannon = "lightning",
	MissileLauncher = "missile",
	Rifle = "gun",
	StarburstLauncher = "vertical missile",
	TorpedoLauncher = "torpedo",
}

local UnseenAttackers = {}

---Tells only one of eight directions, so that it gives no more away than a shell in flight does.
---@param unitID UnitID
---@param attackerID UnitID
---@return integer? sector nil when either has no position any more
function UnseenAttackers.GetSector(unitID, attackerID)
	local x, _, z = Spring.GetUnitPosition(unitID)
	local attackerX, _, attackerZ = Spring.GetUnitPosition(attackerID)
	if not x or not attackerX then
		return nil
	end
	return math.floor(math.atan2(attackerZ - z, attackerX - x) / SECTOR + 0.5) % 8
end

---@param x number
---@param z number
---@param angle number
---@param allyTeamID AllyteamID
---@return number distance to the first place in that direction that the team does not see
local function getSightEdge(x, z, angle, allyTeamID)
	local stepX, stepZ = STEP * math.cos(angle), STEP * math.sin(angle)
	for i = 1, MAX_RANGE / STEP do
		local atX, atZ = x + i * stepX, z + i * stepZ
		if not Spring.IsPosInLos(atX, Spring.GetGroundHeight(atX, atZ), atZ, allyTeamID) then
			return i * STEP
		end
	end
	return MAX_RANGE
end

---@param unitID UnitID that was hit
---@param sector integer
---@param allyTeamID AllyteamID
---@param weaponDefID WeaponDefID? negative for damage that no weapon did
---@return { direction: string, min_range: number, weapon: string? }?
function UnseenAttackers.Describe(unitID, sector, allyTeamID, weaponDefID)
	local x, _, z = Spring.GetUnitPosition(unitID)
	if not x then
		return nil
	end
	local nearest = MAX_RANGE
	for ray = 0, RAYS - 1 do
		local angle = (sector - 0.5 + ray / (RAYS - 1)) * SECTOR
		nearest = math.min(nearest, getSightEdge(x, z, angle, allyTeamID))
	end
	local weaponDef = weaponDefID and WeaponDefs[weaponDefID]
	return { direction = DIRECTIONS[sector], min_range = nearest, weapon = weaponDef and WEAPONS[weaponDef.type] }
end

return UnseenAttackers
