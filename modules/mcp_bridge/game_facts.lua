-- What the bridge needs to know of the game it runs in, here for Beyond All Reason. zero_k/game_facts.lua stands in for
-- this file in Zero-K, so keep the functions of both alike.

local windFunctions = require("common/wind_functions")

local ECONOMY_GROUPS = { energy = true, metal = true }

-- Any aircraft is in all of these, so a weapon limited to one of them still reaches aircraft.
local AIRCRAFT_CATEGORIES = { "vtol", "notsub", "notship", "nothover", "all", "mobile" }

local GameFacts = {}

---Whether units in a fight step back, dodge and pick targets without the bridge.
GameFacts.UNITS_STEER_THEMSELVES = false

---@param unitDef UnitDef of a building
---@return boolean
function GameFacts.IsEconomy(unitDef)
	return ECONOMY_GROUPS[unitDef.customParams.unitgroup] or false
end

---@param unitDef UnitDef
---@return boolean
function GameFacts.IsCommander(unitDef)
	return unitDef.customParams.iscommander ~= nil
end

---Whether the unit only looks like a builder: aircraft repair on it.
---@param unitDef UnitDef
---@return boolean
function GameFacts.IsAirPad(unitDef)
	return unitDef.customParams.isairbase ~= nil
end

---@param unitDef UnitDef
---@return boolean
function GameFacts.IsExtractor(unitDef)
	return (unitDef.extractsMetal or 0) > 0
end

---@param unitDef UnitDef
---@return boolean
function GameFacts.IsGeothermal(unitDef)
	return unitDef.customParams.geothermal ~= nil
end

---@param unitDef UnitDef
---@return integer? nil in a game without tech levels
function GameFacts.GetTechLevel(unitDef)
	return tonumber(unitDef.customParams.techlevel) or 1
end

---@param unitDef UnitDef
---@return boolean
function GameFacts.MakesEnergy(unitDef)
	return unitDef.energyMake > 0 or unitDef.energyUpkeep < 0 or unitDef.windGenerator > 0 or unitDef.tidalGenerator > 0
end

---@param unitDef UnitDef
---@return number
function GameFacts.GetEnergyMake(unitDef)
	-- Solar collectors have a negative upkeep instead of an output.
	local energy = unitDef.energyMake + math.max(-unitDef.energyUpkeep, 0)
	if unitDef.windGenerator > 0 then
		energy = energy + math.min(windFunctions.getAverageWind(), unitDef.windGenerator)
	end
	return energy + unitDef.tidalGenerator * Game.tidal
end

---@param unitDef UnitDef
---@param worth number? of an average metal spot
---@return number? metalMake nil for an extractor without a spot to judge by
function GameFacts.GetMetalMake(unitDef, worth)
	if GameFacts.IsExtractor(unitDef) then
		return worth and worth * unitDef.extractsMetal
	end
	local capacity = tonumber(unitDef.customParams.energyconv_capacity) or 0
	local efficiency = tonumber(unitDef.customParams.energyconv_efficiency) or 0
	return unitDef.metalMake + capacity * efficiency
end

-- The game has no more than low and high, and high is what every builder starts with.
GameFacts.PRIORITIES = { low = 0, normal = 1 }

---Whether the game lets the unit's work wait for that of others.
---@param _unitID UnitID
---@param unitDef UnitDef
---@return boolean
function GameFacts.HasPriority(_unitID, unitDef)
	return (unitDef.canAssist and unitDef.buildSpeed > 0) or #unitDef.buildOptions > 0
end

---@param unitID UnitID
---@return "low"|"normal"|"high"
function GameFacts.GetPriority(unitID)
	return Spring.GetUnitRulesParam(unitID, "builderPriority") == GameFacts.PRIORITIES.low and "low" or "normal"
end

---@param targets table<string, boolean> categories that a weapon may fire at
---@return boolean
function GameFacts.HitsAircraft(targets)
	for _, category in ipairs(AIRCRAFT_CATEGORIES) do
		if targets[category] then
			return true
		end
	end
	return false
end

---@param targets table<string, boolean>
---@return boolean
function GameFacts.HitsOnlyAircraft(targets)
	return next(targets) == "vtol" and next(targets, "vtol") == nil
end

---@param teamID TeamID
---@param resource "metal"|"energy"
---@return number? current
---@return number? storage
---@return number? pull
---@return number? income
---@return number? expense
function GameFacts.GetResource(teamID, resource)
	return Spring.GetTeamResources(teamID, resource)
end

---@return number least
---@return number most
---@return number now
function GameFacts.GetWind()
	local _, _, _, strength = Spring.GetWind()
	return Game.windMin, Game.windMax, strength
end

---@return boolean
function GameFacts.HasLava()
	return BAR.Lava.isLavaMap
end

---Picks who did it from what a gadget's UnitDamaged gets after the weapon, which each game has in an order of its own.
---@param _projectileID ProjectileID?
---@param attackerID UnitID?
---@param _attackerDefID UnitDefID?
---@param attackerTeam TeamID?
---@return UnitID? attackerID
---@return TeamID? attackerTeam
function GameFacts.ReadAttacker(_projectileID, attackerID, _attackerDefID, attackerTeam)
	return attackerID, attackerTeam
end

---@param weaponDef WeaponDef of an anti-nuke
---@return number range
function GameFacts.GetCover(weaponDef)
	return weaponDef.coverageRange
end

---What one stocked missile takes.
---@param _unitDef UnitDef
---@param weaponDef WeaponDef
---@return number metal
---@return number energy
---@return number seconds
function GameFacts.GetMissileCost(_unitDef, weaponDef)
	return weaponDef.metalCost, weaponDef.energyCost, weaponDef.stockpileTime / Game.gameSpeed
end

return GameFacts
