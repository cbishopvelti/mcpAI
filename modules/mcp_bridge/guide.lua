-- The strategy guide that clients read once, at the start of a match. Sources: README.md in this folder.
-- Every word stays in the client's context for the rest of the match, so keep the whole result under 3600 characters.
-- What the match decides, such as ranges and how it is won, is read from the game, not written here.

local teams = require("modules/mcp_bridge/teams")
local windFunctions = require("common/wind_functions")

local PREFIXES = { armada = "arm", cortex = "cor", legion = "leg" }

local WIN_CONDITIONS = {
	com = "A side loses when all of its commanders are dead, and everything it has left blows up. Kill the enemy's, keep yours alive.",
	own_com = "A player whose commander dies is out at once. Kill the enemy commanders, keep yours alive.",
	builders = "A side loses when it has no builders left: commanders, factories and construction units. Killing the commander is not enough.",
	killall = "A side loses when its last unit and building is gone. Killing the commander is not enough.",
	dominion = "Dominion: hold territory for points. A side below the threshold at a deadline is out, and so is one without commanders. The most points at the last deadline win.",
	neverend = "None: this match never ends by itself.",
}

-- By faction prefix. {role} in the text becomes the name of the reader's own unit.
local UNITS = {
	arm = {
		silo = "armsilo",
		antinuke = "armamd",
		wind = "armwin",
		solar = "armsolar",
		extractor = "armmoho",
		reactor = "armfus",
		converter = "armmmkr",
		turret = "armnanotc",
		scout = "armpeep",
		shield = "armgate",
		bomber = "armpnix",
		rocket = "armmerl",
	},
	cor = {
		silo = "corsilo",
		antinuke = "corfmd",
		wind = "corwin",
		solar = "corsolar",
		extractor = "cormoho",
		reactor = "corfus",
		converter = "cormmkr",
		turret = "cornanotc",
		scout = "corfink",
		shield = "corgate",
		bomber = "corhurc",
		rocket = "corvroc",
	},
	leg = {
		silo = "legsilo",
		antinuke = "legabm",
		wind = "legwin",
		solar = "legsolar",
		extractor = "legmoho",
		reactor = "legfus",
		converter = "legadveconv",
		turret = "legnanotc",
		scout = "legfig",
		shield = "legdeflector",
		bomber = "legnap",
		rocket = "legavroc",
	},
}

local DEFENCES = {
	arm = { "armllt", "armhlt", "armguard", "armpb", "armamb", "armanni", "armbrtha" },
	cor = { "corllt", "corhlt", "corpun", "corvipe", "cordoom", "cortoast", "corbhmth", "corint" },
	leg = { "leglht", "legmg", "legcluster", "legapopupdef", "legbastion", "legacluster", "legperdition", "leglrpc" },
}

local SIEGE = {
	arm = { "armart", "armmart", "armmerl", "armvang", "armbrtha" },
	cor = { "corwolv", "cormart", "corvroc", "corcat", "cortron", "corint" },
	leg = { "legbar", "legamcluster", "legavroc", "legperdition", "legelrpcmech", "leglrpc" },
}

local TEXT = [[
ECONOMY
Rough targets; if you are behind, fix that first:
- 5 min: every safe metal spot near you, 10 metal/s, 3+ constructors
- 10 min: 20 metal/s and 500 energy/s, then a tech 2 factory (strong players: 5-8 min)
- 20 min: 50 metal/s, 2000 energy/s, advanced extractors on your spots, first fusion reactor
- 30 min: 80+ metal/s, 4000+ energy/s
If metal piles up, add build power: construction turrets{turret} by the factory before a second factory. If it runs out, add income or low `priority`, not factories.
{energy}
Advanced extractors{extractor} yield about 4 times a basic one: upgrade safe spots before taking exposed ones. When no safe spot is left, build fusion reactors{reactor} and advanced converters{converter}. Reactors explode: keep them apart, and away from factories.
Leave open ground in front of the side a factory faces, or its units get stuck. Reclaim wrecks after every fight.

SCOUT
The enemy base need not mirror yours. Find it in the first minutes with a cheap fast unit, then look again by air{scout} every 2 minutes and before each attack. Assume that buildings you saw still stand when they are out of sight. If units die to something unseen, look for a long-range gun nearby.

ATTACK
Gather 10 or more, out of enemy range, check `compare_strength`, and go in together, never one by one. Pull damaged units back to repair. After a failed attack, change the weapon or the place.
Never gather or build within range of a known gun; compare `enemy_defence_ranges`. High ground adds range to cannons.
Against a fortified position:
1. Go around it and kill extractors, constructors and reactors.
2. Outrange it: `siege_ranges`. Rocket trucks{rocket} beat most defences, but not the heaviest plasma guns; those need the longer-ranged ones. Siege units need sight of the target and guards.
3. Bomb it{bomber}, if it has little anti-air. Flak, missiles and fighters shred bombers, so scout for them first.
Plasma shields{shield} stop cannon shells, yours and long-range ones, until drained. Rockets, lasers and bombs pass.

NUKES
A silo{silo} can end a base from anywhere, but an anti-nuke{antinuke} stops each missile aimed near it while it has rockets. Scout for them before you build a silo or pick a target. Build your own by your base once the enemy may have a silo. Both build missiles by themselves, and those cost a lot: `stockpile` sets how many.

DEFEND
Keep a group at each way in, not all in the middle. Put a turret or two at outer extractors, anti-air at home before enemy bombers come, and your commander behind the front (stay_within): it fights well early, and is a target later.

The game outruns you. Queue long, use repeat on factories, and leave routine to groups with standing orders (set_group): claim_metal and balance_economy for one spare constructor, rebuild and reclaim for another, an army with join_from your factory, avoid_guns, retreat and withdraw to your construction turrets, and defend or attack_when_gathered with repeat. Later a plane with scout.]]

local Guide = {}

---@param teamID TeamID
---@return string? prefix nil while the faction is not known
local function getPrefix(teamID)
	return PREFIXES[teams.GetFaction(teamID)]
end

---@return string
local function getWinCondition()
	local gametype = BAR.Utilities.Gametype
	if gametype.IsRaptors() then
		return "Survive the raptors until their queen comes, and kill her. Your side loses when its commanders are dead."
	elseif gametype.IsScavengers() then
		return "Survive the scavengers until their boss comes, and kill it. Your side loses when its commanders are dead."
	end
	return WIN_CONDITIONS[Spring.GetModOptions().deathmode] or WIN_CONDITIONS.com
end

---@param names string[]
---@param ranges table<string, integer> gets the range of each unit that this game has
local function addRanges(names, ranges)
	for _, name in ipairs(names) do
		local unitDef = UnitDefNames[name]
		if unitDef then
			ranges[name] = math.floor(unitDef.maxWeaponRange + 0.5)
		end
	end
end

---@param teamID TeamID
---@return table<string, integer>
local function getEnemyDefenceRanges(teamID)
	local ranges = {}
	for _, otherID in ipairs(Spring.GetTeamList()) do
		if not Spring.AreTeamsAllied(teamID, otherID) then
			addRanges(DEFENCES[getPrefix(otherID)] or {}, ranges)
		end
	end
	return ranges
end

---@return string
local function getEnergyAdvice()
	local wind = windFunctions.getAverageWind()
	local advice = windFunctions.isGoodWind() and "build wind generators{wind}, and some storage for lulls"
		or "build solar collectors{solar}, not wind generators"
	return ("Wind averages %.0f here: %s. Running out of energy stops building and lasers, so stay ahead of it."):format(
		wind,
		advice
	)
end

---@param teamID TeamID
---@return table
function Guide.Get(teamID)
	local prefix = getPrefix(teamID)
	local units = UNITS[prefix] or {}
	local text = TEXT:gsub("{energy}", getEnergyAdvice):gsub("{(%a+)}", function(role)
		return units[role] and UnitDefNames[units[role]] and (" (%s)"):format(units[role]) or ""
	end)
	local siegeRanges = {}
	addRanges(SIEGE[prefix] or {}, siegeRanges)
	local enemyRanges = getEnemyDefenceRanges(teamID)
	return {
		win_condition = getWinCondition(),
		guide = text,
		siege_ranges = next(siegeRanges) and siegeRanges or nil,
		enemy_defence_ranges = next(enemyRanges) and enemyRanges or nil,
	}
end

return Guide
