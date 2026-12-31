local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MY_TEAM, ENEMY_TEAM = 0, 1
local TANK, RAIDER, TOWER, SOLAR, FIGHTER = 1, 2, 3, 4, 5

describe("MCP bridge strength", function()
	local Strength ---@type table
	local units ---@type table<integer, table>
	local memories ---@type table[]
	local contacts ---@type table[]
	local groups = {
		getOrderable = function(_, name)
			if name == "army" then
				return { 1, 2 }, 0
			end
			return nil, "There is no group " .. name
		end,
	}

	before_each(function()
		units, memories, contacts = {}, {}, {}
		local damages = { [TANK] = { 100, 0 }, [RAIDER] = { 100, 0 }, [TOWER] = { 100, 0 }, [SOLAR] = { 0, 0 } }
		damages[FIGHTER] = { 0, 50 }
		local ranges = { [TANK] = 400, [RAIDER] = 200, [TOWER] = 800, [SOLAR] = 0, [FIGHTER] = 0 }
		local env = SpecEnv.new({
			UnitDefs = {
				[TANK] = { id = TANK, name = "tank", speed = 50, health = 1000, metalCost = 200 },
				[RAIDER] = { id = RAIDER, name = "raider", speed = 90, health = 1000, metalCost = 50 },
				[TOWER] = { id = TOWER, name = "tower", speed = 0, health = 1000, metalCost = 90 },
				[SOLAR] = { id = SOLAR, name = "solar", speed = 0, health = 300, metalCost = 150 },
				[FIGHTER] = { id = FIGHTER, name = "fighter", speed = 300, health = 100, metalCost = 70, canFly = true },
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
				},
				["modules/mcp_bridge/unit_kinds.lua"] = {
					GetKind = function(unitDefID)
						return unitDefID == SOLAR and "economy" or "combat"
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
					return false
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

	local function addEnemies(count, def, x)
		for _ = 1, count do
			contacts[#contacts + 1] =
				{ unitID = 100 + #contacts, defID = def, x = x or 5000, z = 5000, isMoving = true }
		end
	end

	local function compare(params)
		params = params or {}
		params.x, params.z = params.x or 5000, params.z or 5000
		return Strength.Compare(MY_TEAM, params, groups, contacts)
	end

	it("grows with the square of the numbers, and counts the damage taken", function()
		addOwn(4, TANK)
		addEnemies(2, TANK)
		assert.same({
			yours = { units = { tank = 4 }, metal = 800, range = 400 },
			enemy = { units = { tank = 2 }, metal = 400, range = 400 },
			advantage = 4,
			in_sight = false,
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

	it("adds remembered buildings, and those that reach the place, but not what is far away or unarmed", function()
		addOwn(4, TANK)
		memories = { { defID = TOWER, x = 5700, z = 5000 }, { defID = SOLAR, x = 5000, z = 5000 } }
		addEnemies(1, TOWER, 5900)
		addEnemies(3, TANK, 5700)
		assert.same({ tower = 1 }, compare({ radius = 500 }).enemy.units)
		assert.same({ tower = 2, tank = 3 }, compare().enemy.units)
	end)

	it("takes a dot on radar for an average enemy, and leaves out advantage without enemies", function()
		addOwn(4, TANK)
		assert.is_nil(compare().advantage)
		addEnemies(2, nil)
		assert.same({ unknown = 2 }, compare().enemy.units)
		assert.equal(4, compare().advantage)
		addEnemies(2, TANK)
		assert.same({ unknown = 2, tank = 2 }, compare().enemy.units)
		assert.equal(1, compare().advantage)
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
