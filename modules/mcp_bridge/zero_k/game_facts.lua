-- What the bridge needs to know of Zero-K. It keeps much of its economy in Lua code, with the numbers in customParams
-- and rules params. The functions are described in ../game_facts.lua.

local HIDDEN_STORAGE = 10000 -- as in LuaRules/Configs/constants.lua: storage that the game keeps for itself
local AIRCRAFT_CATEGORIES = { "fixedwing", "gunship" }

local GameFacts = {}

GameFacts.UNITS_STEER_THEMSELVES = true -- its "unit AI"

function GameFacts.IsEconomy(unitDef)
	return GameFacts.IsExtractor(unitDef) or (not unitDef.isFactory and GameFacts.MakesEnergy(unitDef))
end

function GameFacts.IsCommander(unitDef)
	return unitDef.customParams.commtype ~= nil or unitDef.customParams.dynamic_comm ~= nil
end

function GameFacts.IsAirPad(unitDef)
	return unitDef.name == "staticrearm"
end

function GameFacts.IsExtractor(unitDef)
	return unitDef.customParams.metal_extractor_mult ~= nil
end

function GameFacts.IsGeothermal(unitDef)
	return unitDef.needGeo or false
end

function GameFacts.GetTechLevel()
	return nil
end

function GameFacts.MakesEnergy(unitDef)
	return GameFacts.GetEnergyMake(unitDef) > 0
end

function GameFacts.GetEnergyMake(unitDef)
	if unitDef.customParams.windgen then
		local least, most = GameFacts.GetWind()
		return (least + most) / 2
	end
	return tonumber(unitDef.customParams.income_energy) or 0
end

function GameFacts.GetMetalMake(unitDef, worth)
	if GameFacts.IsExtractor(unitDef) then
		return worth and worth * unitDef.customParams.metal_extractor_mult
	end
	return tonumber(unitDef.customParams.income_metal) or 0
end

GameFacts.PRIORITIES = { low = 0, normal = 1, high = 2 }

function GameFacts.HasPriority(unitID, unitDef)
	-- a building has one of its own while it is under construction, which goes before that of its builders
	return unitDef.buildSpeed > 0 or Spring.GetUnitIsBeingBuilt(unitID) or false
end

function GameFacts.GetPriority(unitID)
	local priority = Spring.GetUnitRulesParam(unitID, "buildpriority")
	return priority == 0 and "low" or priority == 2 and "high" or "normal"
end

function GameFacts.HitsAircraft(targets)
	for _, category in ipairs(AIRCRAFT_CATEGORIES) do
		if targets[category] then
			return true
		end
	end
	return false
end

function GameFacts.HitsOnlyAircraft(targets)
	for category in pairs(targets) do
		if category ~= AIRCRAFT_CATEGORIES[1] and category ~= AIRCRAFT_CATEGORIES[2] then
			return false
		end
	end
	return next(targets) ~= nil
end

---Counts as the resource bar of the game does. Zero-K shares the energy of allies in Lua code, and tells the engine only
---what is left.
function GameFacts.GetResource(teamID, resource)
	local current, storage, pull, income, expense = Spring.GetTeamResources(teamID, resource)
	if not current then
		return nil
	end
	local function readRule(name)
		return Spring.GetTeamRulesParam(teamID, name) or 0
	end
	storage = math.max(storage - HIDDEN_STORAGE, 0)
	if resource == "energy" then
		income = income - math.max(readRule("OD_energyChange"), 0) + readRule("OD_energyIncome")
		pull = pull + readRule("extraEnergyPull")
	else
		pull = pull + readRule("extraMetalPull")
	end
	return math.min(current, storage), storage, pull, income, expense
end

function GameFacts.GetWind()
	local most = Spring.GetGameRulesParam("WindMax") or 0
	-- the strength is a share of the most
	return Spring.GetGameRulesParam("WindMin") or 0, most, (Spring.GetGameRulesParam("WindStrength") or 0) * most
end

function GameFacts.HasLava()
	return false
end

function GameFacts.ReadAttacker(attackerID, _attackerDefID, attackerTeam)
	return attackerID, attackerTeam
end

function GameFacts.GetCover(weaponDef)
	return tonumber(weaponDef.customParams.nuke_coverage) or weaponDef.coverageRange
end

function GameFacts.GetMissileCost(unitDef)
	local cost = tonumber(unitDef.customParams.stockpilecost) or 0
	return cost, cost, tonumber(unitDef.customParams.stockpiletime) or 0
end

return GameFacts
