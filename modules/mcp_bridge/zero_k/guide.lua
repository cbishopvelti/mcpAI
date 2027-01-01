-- The strategy guide for Zero-K. As for the one of Beyond All Reason, keep the whole result under 3600 characters: every
-- word stays in the client's context for the rest of the match. Ranges are read from the game.

local DEFENCES = {
	"turretlaser",
	"turretriot",
	"turretmissile",
	"turretheavylaser",
	"turretgauss",
	"turretheavy",
	"turretantiheavy",
	"staticarty",
	"staticheavyarty",
}

local SIEGE = {
	"cloakarty",
	"shieldarty",
	"veharty",
	"vehheavyarty",
	"tankarty",
	"tankheavyarty",
	"hoverarty",
	"jumparty",
	"shiparty",
	"striderarty",
	"staticarty",
	"staticheavyarty",
}

local TEXT = [[
Zero-K is not Beyond All Reason: there are no tech levels, no metal converters and no factions. Everyone can build everything.

ECONOMY
- Every unit and building costs as much energy as metal, so energy income must at least match metal income. Without energy, building stops. Give what matters most high `priority`.
- Your commander places your first factory (names start with `factory`) for free and at once: build it first. Queue two constructors, a scout and raiders, on repeat.
- Metal comes from spots: put an extractor (staticmex) on every one you can hold. Take the near ones in the first minutes, and go on expanding for the whole match.
- Energy: energywind is cheapest on high ground, energysolar is sturdy; later energyfusion. An energygeo needs a geothermal spot. energysingu explodes hard, so keep it apart.
- Overdrive: spare energy raises the yield of extractors that are linked to it. Power plants and extractors link when they stand close together; energypylon links over longer distances.
- Do not let metal pile up. Storage is small. Add build power: staticcon beside the factory, and more constructors. Caretakers (staticcon) also repair and reclaim.
- Reclaim wrecks after every fight. They hold a large share of the metal.
- A second factory costs a lot. Choose one that answers what the enemy has or that suits the ground, such as spiders for cliffs.

SCOUT
Look for the enemy early with a cheap fast unit, and again before each attack. planescout sees far. Radar (staticradar) is cheap: place it on high ground.

FIGHT
- Each factory has the same roles: raiders beat skirmishers and hunt extractors and constructors, riots beat raiders, skirmishers outrange riots, assaults take turrets. `get_unit_type` tells which is which. Mix them and counter what you see.
- Raid early and all the time. Undefended extractors are the best target.
- Gather 8 or more out of enemy range, check `compare_strength`, and go in together. Pull damaged units back: they repair near staticcon.
- Never gather within range of a known gun; compare `enemy_defence_ranges`. To break a fortified position go around it, or use artillery from `siege_ranges` with guards and sight of the target.
- turretheavy, turretantiheavy and staticarty only fire while linked to 50 energy of power plants: kill the plants or pylons.

DEFEND
turretlaser at outer extractors, turretriot against raiders, turretmissile against aircraft and skirmishers. Build real anti-air (turretaalaser, turretaaflak) once enemy planes show. Keep the commander behind the front (stay_within, evade).

NUKES
staticnuke is very expensive, and builds a missile only when ordered: `stockpile` with a count. staticantinuke stops missiles aimed near it.

You think slower than the game runs. Queue long, use repeat on factories, and leave routine to groups with standing orders (set_group): claim_metal with staticmex and balance_economy (power energysolar, build_power staticcon) for spare constructors, rebuild and reclaim for another, an army with join_from your factory, avoid_guns, retreat and withdraw to a staticcon, and defend or attack_when_gathered with repeat.]]

local Guide = {}

---@param names string[]
---@return table<string, integer>
local function getRanges(names)
	local ranges = {}
	for _, name in ipairs(names) do
		local unitDef = UnitDefNames[name]
		if unitDef then
			ranges[name] = math.floor(unitDef.maxWeaponRange + 0.5)
		end
	end
	return ranges
end

---@return table
function Guide.Get()
	return {
		win_condition = "A side loses when its last unit and building is gone. Killing the commander is not enough.",
		guide = TEXT,
		siege_ranges = getRanges(SIEGE),
		enemy_defence_ranges = getRanges(DEFENCES),
	}
end

return Guide
