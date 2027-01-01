local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MY_TEAM, ENEMY_TEAM = 0, 1
local TANK, RAIDER, TOWER, SOLAR, FIGHTER, NANO = 1, 2, 3, 4, 5, 6

describe("MCP bridge strength", function()
	local Strength ---@type table
	local units ---@type table<integer, table>
	local memories ---@type table[]
	local contacts ---@type table[]
	local remembered ---@type table[] mobile enemies out of sight
	local isSeen ---@type boolean
	local scouted ---@type number share of the place
	local enemies = {
		getVisible = function()
			return contacts
		end,
		getRemembered = function()
			return remembered
		end,
	}
	local groups = {
		getOrderable = function(_, name)
			if name == "army" then
				return { 1, 2 }, 0
			end
			return nil, "There is no group " .. name
		end,
	}

	before_each(function()
		units, memories, contacts, remembered, isSeen = {}, {}, {}, {}, false
		scouted = 1
		local damages = { [TANK] = { 100, 0 }, [RAIDER] = { 100, 0 }, [TOWER] = { 100, 0 }, [SOLAR] = { 0, 0 } }
		damages[FIGHTER] = { 0, 50 }
		damages[NANO] = { 0, 0 }
		local ranges = { [TANK] = 400, [RAIDER] = 200, [TOWER] = 800, [SOLAR] = 0, [FIGHTER] = 0, [NANO] = 0 }
		local env = SpecEnv.new({
			Game = { gameSpeed = 30 },
			UnitDefs = {
				[TANK] = { id = TANK, name = "tank", speed = 50, health = 1000, buildTime = 2000, metalCost = 200 },
				[RAIDER] = { id = RAIDER, name = "raider", speed = 90, health = 1000, metalCost = 50 },
				[TOWER] = { id = TOWER, name = "tower", speed = 0, health = 1000, metalCost = 90 },
				[SOLAR] = { id = SOLAR, name = "solar", speed = 0, health = 300, metalCost = 150 },
				[FIGHTER] = { id = FIGHTER, name = "fighter", speed = 300, health = 100, metalCost = 70, canFly = true },
				[NANO] = { id = NANO, name = "nano", speed = 0, health = 500, buildSpeed = 200, buildDistance = 400 },
			},
			includes = {
				["modules/mcp_bridge/enemy_groups.lua"] = {
					IsMoving = function(contact)
						return contact.isMoving
					end,
				},
				["modules/mcp_bridge/enemy_memory.lua"] = {
					GetUnseen = function()
						return memories
					end,
					Get = function(_, unitID)
						return unitID == 100 and { defID = TOWER, x = 5100, z = 5000 } or nil
					end,
				},
				["modules/mcp_bridge/unit_kinds.lua"] = {
					GetKind = function(unitDefID)
						return ({ [SOLAR] = "economy", [NANO] = "builder" })[unitDefID] or "combat"
					end,
					GetDamageByTarget = function(unitDef)
						return damages[unitDef.id][1], damages[unitDef.id][2]
					end,
					GetSurfaceRange = function(unitDef)
						return ranges[unitDef.id]
					end,
				},
			},
			Spring = {
				GetTeamUnits = function()
					return table.sortedKeys(units)
				end,
				GetUnitTeam = function(unitID)
					return units[unitID] and (units[unitID].team or MY_TEAM)
				end,
				GetUnitDefID = function(unitID)
					return units[unitID].def
				end,
				GetUnitIsDead = function()
					return false
				end,
				GetUnitIsBeingBuilt = function(unitID)
					return units[unitID].isBeingBuilt or false
				end,
				GetUnitHealth = function(unitID)
					local unit = units[unitID]
					if unit then
						return unit.health or 1000, 1000, 0, 0, unit.progress or 1
					end
				end,
				GetGroundHeight = function()
					return 0
				end,
				IsPosInLos = function()
					return isSeen
				end,
				GetGameFrame = function()
					return 9000
				end,
				AreTeamsAllied = function(a, b)
					return a == b
				end,
				GetUnitPosition = function(unitID)
					return units[unitID].x or 5000, 0, 5000
				end,
				GetUnitsInCylinder = function(x, _, radius)
					return table.filterArray(table.sortedKeys(units), function(unitID)
						return math.abs((units[unitID].x or 5000) - x) <= radius
					end)
				end,
			},
		})
		Strength = SpecEnv.include(env, "modules/mcp_bridge/strength.lua")
	end)

	local function addOwn(count, def, health)
		for _ = 1, count do
			units[#units + 1] = { def = def, health = health }
		end
	end

	local function addEnemies(count, def, x, isStanding)
		for _ = 1, count do
			contacts[#contacts + 1] =
				{ unitID = 101 + #contacts, defID = def, x = x or 5000, z = 5000, isMoving = not isStanding }
		end
	end

	local function compare(params)
		params = params or {}
		params.x, params.z = params.x or 5000, params.z or 5000
		return Strength.Compare(MY_TEAM, params, groups, enemies, {
			getShare = function()
				return scouted
			end,
		})
	end

	it("grows with the square of the numbers, and counts the damage taken", function()
		addOwn(4, TANK)
		addEnemies(2, TANK)
		assert.same({
			yours = { units = { tank = 4 }, metal = 800, range = 400 },
			enemy = { units = { tank = 2 }, metal = 400, range = 400 },
			advantage = 4,
			scouted = 1,
		}, compare())
		units = {}
		addOwn(4, TANK, 250)
		assert.equal(1, compare().advantage)
	end)

	it("favours the longer range, and less so for turrets", function()
		addOwn(4, RAIDER)
		addEnemies(4, TANK)
		assert.equal(0.13, compare().advantage)
		contacts = {}
		addEnemies(4, TOWER)
		assert.equal(0.5, compare().advantage)
	end)

	it("takes the repairs of construction turrets in reach off the damage, but never all of it", function()
		addOwn(4, TANK)
		addEnemies(2, TANK)
		addEnemies(1, NANO, 5300)
		addEnemies(1, NANO, 5500)
		local result = compare()
		-- 200 build power restores 100 of the 400 damage in a second
		assert.equal(3, result.advantage)
		assert.same({ tank = 2 }, result.enemy.units)
		assert.same({ 1, 100 }, { result.enemy.repair_turrets, result.enemy.repair_per_second })
		memories = { { defID = NANO, x = 5100, z = 5000 }, { defID = NANO, x = 5100, z = 5000 } }
		addEnemies(3, NANO, 5200)
		assert.equal(0.8, compare().advantage)
	end)

	it("adds remembered buildings, and those that reach the place, but not what is far away or unarmed", function()
		addOwn(4, TANK)
		memories = { { defID = TOWER, x = 5700, z = 5000 }, { defID = SOLAR, x = 5000, z = 5000 } }
		addEnemies(1, TOWER, 5900)
		addEnemies(3, TANK, 5700)
		assert.same({ tower = 1 }, compare({ radius = 500 }).enemy.units)
		assert.same({ tower = 2, tank = 3 }, compare().enemy.units)
	end)

	it("takes a dot on radar for the average enemy unit seen anywhere, and says that this is a guess", function()
		addOwn(4, TANK)
		assert.is_nil(compare().advantage)
		addEnemies(2, nil)
		local result = compare()
		assert.same({ unknown = 2 }, result.enemy.units)
		assert.equal(4, result.advantage)
		assert.equal(400, result.enemy.metal)
		assert.matches("2 of 2 enemies are only dots on radar.+your own units", result.warning)
		addEnemies(3, RAIDER, 9000)
		result = compare()
		assert.equal(100, result.enemy.metal)
		assert.matches("the average enemy unit you saw", result.warning)
	end)

	it("does not take a camp of dots that stand still for an easy target", function()
		addOwn(4, TANK)
		addEnemies(1, nil)
		addEnemies(20, nil, 5000, true)
		local result = compare()
		assert.same({ unknown = 21 }, result.enemy.units)
		assert.equal(4200, result.enemy.metal)
		assert.equal(0.04, result.advantage)
		assert.matches("20 of them stand still", result.warning)
	end)

	it("warns of a place that nobody sees, and not when most enemies there are known", function()
		addOwn(4, TANK)
		scouted = 0
		assert.matches("seen 0%% of this place", compare().warning)
		scouted = 1
		assert.is_nil(compare().warning)
		addEnemies(3, TANK)
		addEnemies(1, nil)
		assert.is_nil(compare().warning)
	end)

	it("allows for an army as large as the team's in a place that it has not seen lately", function()
		addOwn(4, TANK)
		addEnemies(1, TOWER)
		assert.equal(8, compare().advantage)
		assert.is_nil(compare().at_best)

		scouted = 0
		local result = compare({ unit_ids = { 1, 2 } })
		assert.equal(2, result.at_best)
		assert.equal(0.09, result.advantage) -- 2 tanks against 4 and a tower
		assert.equal(0, result.scouted)
		assert.same({ tower = 1 }, result.enemy.units)
		assert.matches("an army worth 800 metal", result.warning)

		scouted = 0.5
		assert.matches("an army worth 400 metal", compare().warning)
		-- what the team sees elsewhere, or knows at the place, is not hidden there
		addEnemies(1, TANK, 9000)
		addEnemies(1, TANK)
		assert.matches("an army worth 200 metal", compare().warning)
		addEnemies(9, TANK, 9000)
		assert.is_nil(compare().at_best)
	end)

	it("knows a dot at the place of a building that it remembers", function()
		addOwn(4, TANK)
		contacts = { { unitID = 100, x = 5100, z = 5000 } }
		assert.same({ tower = 1 }, compare().enemy.units)
		contacts[1].x = 5200
		assert.same({ unknown = 1 }, compare().enemy.units)
	end)

	it(
		"counts an army that went out of sight lately, once also when it is on radar, until its place is seen empty",
		function()
			addOwn(4, TANK)
			for i = 1, 3 do
				remembered[i] = { defID = TANK, x = 5200, z = 5000, frame = 9000 - 60 * 30 }
			end
			assert.same({ tank = 3 }, compare().enemy.units)
			addEnemies(2, nil)
			assert.same({ tank = 3 }, compare().enemy.units)
			addEnemies(2, nil)
			assert.same({ tank = 3, unknown = 1 }, compare().enemy.units)
			contacts, isSeen = {}, true
			assert.same({}, compare().enemy.units)
			isSeen = false
			remembered[1].frame = 9000 - 121 * 30
			assert.same({ tank = 2 }, compare().enemy.units)
		end
	)

	it("judges a fight with all who are near, but without turrets out of reach and dots that stand", function()
		addOwn(2, TANK)
		addEnemies(2, TANK, 5400)
		addEnemies(5, nil, 5400, true)
		memories = { { defID = TOWER, x = 6100, z = 5000 } }
		local function assess(...)
			return Strength.Assess(MY_TEAM, { 1, 2 }, 5000, 5000, enemies, ...)
		end
		assert.same({ advantage = 1, enemies = { tank = 2 } }, assess())
		memories[1].x = 5900
		assert.same({ tank = 2, tower = 1 }, assess().enemies)
		memories = {}
		units[3] = { def = TANK, x = 5500 }
		units[4] = { def = TOWER, x = 5900 }
		assert.equal(7.81, assess().advantage) -- four to two, of which one reaches further
		units[4].x = 6100
		units[2].x = 8000
		assert.equal(1, assess().advantage)
		assert.equal(2.25, assess(true).advantage)
	end)

	it("finds the unit at the front, once an enemy is near", function()
		addOwn(2, TANK)
		units[2].x = 5600
		addEnemies(1, SOLAR, 5650)
		addEnemies(1, nil, 5650, true)
		assert.is_nil(Strength.FindFront(MY_TEAM, { 1, 2 }, enemies))
		addEnemies(1, TANK, 6700)
		assert.equal(5600, (Strength.FindFront(MY_TEAM, { 1, 2 }, enemies)))
		assert.is_nil(Strength.FindFront(MY_TEAM, { 1 }, enemies))
		contacts, memories = {}, { { defID = TOWER, x = 6100, z = 5000 } }
		assert.equal(5600, (Strength.FindFront(MY_TEAM, { 1, 2 }, enemies)))
		assert.is_nil(Strength.FindFront(MY_TEAM, { 1 }, enemies))
	end)

	it("knows that tanks do not hit aircraft, nor fighters tanks", function()
		addOwn(4, TANK)
		addEnemies(4, FIGHTER)
		assert.is_nil(compare().advantage)
	end)

	it("takes a group, units or the whole army", function()
		addOwn(3, TANK)
		addOwn(1, SOLAR)
		units[3].isBeingBuilt = true
		units[9] = { def = TANK, team = ENEMY_TEAM }
		assert.same({ tank = 2 }, compare({ group = "army" }).yours.units)
		assert.same({ tank = 1 }, compare({ unit_ids = { 1, 9, 77 } }).yours.units)
		assert.same({ tank = 3 }, compare().yours.units)
	end)

	it("says what is wrong with a request", function()
		addOwn(1, SOLAR)
		assert.matches("not both", select(2, compare({ group = "army", unit_ids = {} })))
		assert.matches("no group", select(2, compare({ group = "navy" })))
		assert.matches("armed", select(2, compare({ unit_ids = { 1 } })))
		assert.matches("radius", select(2, compare({ radius = 9999 })))
		assert.matches("numbers", select(2, compare({ x = "a" })))
	end)
end)
