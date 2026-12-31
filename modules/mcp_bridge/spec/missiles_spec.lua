local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local SILO, ANTI_NUKE, SHIP, CARRIER, TANK = 1, 2, 3, 4, 5
local MY_TEAM, ENEMY_TEAM = 0, 1

describe("MCP bridge missiles", function()
	local Missiles ---@type table
	local units ---@type table<integer, { team: integer, def: integer, x: number, stock: integer[]? }>
	local remembered ---@type table[]
	local env ---@type table

	before_each(function()
		remembered = {}
		units = {
			[11] = { team = MY_TEAM, def = SILO, x = 100, stock = { 1, 9, 0.257 } },
			[12] = { team = MY_TEAM, def = SILO, x = 200, stock = { 2, 0, 0 } },
			[13] = { team = MY_TEAM, def = CARRIER, x = 300, stock = { 4, 0, 0 } },
			[14] = { team = MY_TEAM, def = ANTI_NUKE, x = 5000, stock = { 0, 20, 0.5 } },
			[15] = { team = MY_TEAM, def = TANK, x = 300 },
		}
		local function weapon(fields)
			return table.merge({ stockpile = true, stockpileTime = 3600, customParams = {} }, fields)
		end
		env = SpecEnv.new({
			Game = { gameSpeed = 30 },
			WeaponDefs = {
				weapon({
					manualFire = true,
					targetable = 1,
					metalCost = 1000,
					energyCost = 125000,
					customParams = { stockpilelimit = "10" },
				}),
				weapon({ interceptor = 1, coverageRange = 2000 }),
				weapon({ customParams = { carried_unit = "armdrone" } }),
				{ customParams = {} },
			},
			UnitDefs = {
				[SILO] = { name = "armsilo", weapons = { { weaponDef = 1 } } },
				[ANTI_NUKE] = { name = "armamd", weapons = { { weaponDef = 2 } } },
				[SHIP] = {
					name = "armseadragon",
					weapons = { { weaponDef = 4 }, { weaponDef = 1 } },
					canManualFire = true,
				},
				[CARRIER] = { name = "armdronecarry", weapons = { { weaponDef = 3 } } },
				[TANK] = { name = "armstump", weapons = { { weaponDef = 4 } } },
			},
			includes = {
				["modules/mcp_bridge/enemy_memory.lua"] = {
					GetUnseen = function()
						return remembered
					end,
				},
			},
			Spring = {
				GetUnitDefID = function(unitID)
					return units[unitID].def
				end,
				GetUnitPosition = function(unitID)
					return units[unitID].x, 0, 0
				end,
				GetUnitStockpile = function(unitID)
					return unpack(units[unitID].stock or {})
				end,
				GetUnitIsBeingBuilt = function()
					return false
				end,
				GetAllUnits = function()
					return table.sortedKeys(units)
				end,
				IsUnitAllied = function(unitID)
					return units[unitID].team == MY_TEAM
				end,
			},
		})
		Missiles = SpecEnv.include(env, "modules/mcp_bridge/missiles.lua")
	end)

	it("tells how many missiles a unit has and wants, and how to launch one", function()
		assert.same(
			{ ready = 1, wanted = 10, limit = 10, progress = 0.26, launch_with = "attack" },
			Missiles.GetState(11)
		)
		assert.same({ ready = 2, wanted = 2, limit = 10, launch_with = "attack" }, Missiles.GetState(12))
		assert.is_nil(Missiles.GetState(13))
		assert.is_nil(Missiles.GetState(15))
		assert.equal("dgun", Missiles.Get(SHIP).launchWith)
		assert.is_nil(Missiles.Get(ANTI_NUKE).launchWith)
	end)

	it("tells what a missile costs", function()
		assert.same({
			metal_cost = 1000,
			energy_cost = 125000,
			seconds = 120,
			limit = 10,
			launch_with = "attack",
		}, Missiles.DescribeType(SILO))
		assert.equal(2000, Missiles.DescribeType(ANTI_NUKE).anti_nuke_range)
	end)

	it("counts the missiles that are ready by unit type", function()
		assert.same({ armsilo = 3, armamd = 0 }, Missiles.CountReady({ 11, 12, 13, 14, 15 }))
		assert.is_nil(Missiles.CountReady({ 13, 15 }))
	end)

	it("finds the anti-nukes that cover a target, of the enemy's that the team knows", function()
		assert.is_nil(Missiles.FindCover(MY_TEAM, 5000, 0))
		units[21] = { team = ENEMY_TEAM, def = ANTI_NUKE, x = 5000 }
		remembered = { { defID = ANTI_NUKE, x = 6000, z = 0 }, { defID = TANK, x = 5000, z = 0 } }
		assert.same({ armamd = 2 }, Missiles.FindCover(MY_TEAM, 5500, 0))
		assert.same({ armamd = 1 }, Missiles.FindCover(MY_TEAM, 7500, 0))
		assert.is_nil(Missiles.FindCover(MY_TEAM, 9000, 0))
	end)
end)
