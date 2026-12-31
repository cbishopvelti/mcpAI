local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MY_TEAM, ENEMY_TEAM, GAIA = 0, 1, 2
local THUD, TOWER, CONSTRUCTOR, COMMANDER = 1, 2, 3, 4
local GUN = { weaponDef = 1, onlyTargets = {} }

describe("MCP bridge enemies on the move", function()
	local units ---@type table<integer, table> what the team sees or has on radar
	local commander ---@type table
	local guards ---@type integer
	local env ---@type table
	local groups ---@type McpEnemyGroups
	local watch ---@type McpCommanderWatch
	local second ---@type integer

	before_each(function()
		units, second, guards = {}, 0, 0
		commander = { def = COMMANDER, x = 5000, z = 5000, health = 1 }
		env = SpecEnv.new({
			Game = { gameSpeed = 30 },
			WeaponDefs = { { type = "Cannon", range = 400, customParams = {} } },
			UnitDefs = {
				[THUD] = { name = "corthud", speed = 50, metalCost = 140, weapons = { GUN }, maxWeaponRange = 400 },
				[TOWER] = { name = "corllt", speed = 0, metalCost = 90, weapons = { GUN }, maxWeaponRange = 400 },
				[CONSTRUCTOR] = { name = "corck", speed = 40, buildSpeed = 80, canAssist = true, metalCost = 120 },
				[COMMANDER] = {
					name = "armcom",
					speed = 40,
					buildSpeed = 300,
					canAssist = true,
					metalCost = 2700,
					weapons = { GUN },
					maxWeaponRange = 400,
					customParams = { iscommander = "1" },
				},
			},
			includes = {
				["common/weapons.lua"] = {},
				["modules/mcp_bridge/game_facts.lua"] = {
					IsCommander = function(unitDef)
						return unitDef.customParams.iscommander ~= nil
					end,
					IsEconomy = function()
						return false
					end,
					IsAirPad = function()
						return false
					end,
					HitsOnlyAircraft = function()
						return false
					end,
				},
			},
			Spring = {
				GetGaiaTeamID = function()
					return GAIA
				end,
				GetAllUnits = function()
					return table.sortedKeys(units)
				end,
				GetUnitTeam = function(unitID)
					return units[unitID].team or ENEMY_TEAM
				end,
				AreTeamsAllied = function(a, b)
					return a == b
				end,
				GetUnitDefID = function(unitID)
					if unitID == 1 then
						return COMMANDER
					end
					return unitID > 900 and TOWER or units[unitID].def
				end,
				GetUnitPosition = function(unitID)
					local unit = unitID == 1 and commander or units[unitID]
					return unit.x, 0, unit.z
				end,
				GetUnitHealth = function()
					return commander.health * 100, 100
				end,
				GetUnitIsDead = function()
					return false
				end,
				GetUnitIsBeingBuilt = function()
					return false
				end,
				GetTeamUnitsByDefs = function(_, defIDs)
					assert.same({ COMMANDER }, defIDs)
					return { 1 }
				end,
				GetUnitsInCylinder = function()
					local found = { 1 }
					for i = 1, guards do
						found[#found + 1] = 900 + i
					end
					return found
				end,
			},
		})
		for _, unitDef in ipairs(env.UnitDefs) do
			unitDef.weapons, unitDef.customParams = unitDef.weapons or {}, unitDef.customParams or {}
			unitDef.buildSpeed, unitDef.buildOptions = unitDef.buildSpeed or 0, {}
		end
		groups = SpecEnv.include(env, "modules/mcp_bridge/enemy_groups.lua").new(MY_TEAM)
		watch = SpecEnv.include(env, "modules/mcp_bridge/commander_watch.lua").new(MY_TEAM)
	end)

	---@param count integer
	---@param def integer?
	---@param x number
	---@param z number
	---@param speedX number?
	local function add(count, def, x, z, speedX)
		local first = 100 + table.count(units)
		for i = 1, count do
			units[first + i] = { def = def, x = x, z = z, speedX = speedX or 0 }
		end
	end

	---@param seconds integer
	---@return table[] events
	local function pass(seconds)
		local events = {}
		for _ = 1, seconds do
			second = second + 1
			for _, unit in pairs(units) do
				unit.x = unit.x + unit.speedX
			end
			groups:look(second * 30)
			table.append(events, watch:check(groups:getVisible(), second * 30))
		end
		return events
	end

	it("gathers armed enemies, with their strength and heading, the strongest first", function()
		add(1, THUD, 8000, 8000)
		add(3, THUD, 2000, 1000, -50)
		add(1, CONSTRUCTOR, 2000, 1000)
		add(1, TOWER, 2000, 1000)
		units[500] = { team = GAIA, def = THUD, x = 1, z = 1, speedX = 0 }
		pass(11)
		assert.same({
			{ x = 1450, z = 1000, units = { corthud = 3 }, metal = 420, heading = "W", speed = 50 },
			{ x = 8000, z = 8000, units = { corthud = 1 }, metal = 140 },
		}, groups:describe())
	end)

	it("counts a dot on radar once it moves", function()
		add(2, nil, 2000, 1000)
		add(1, nil, 6000, 1000, 40)
		assert.same({}, groups:describe())
		pass(12)
		local described = groups:describe()
		assert.equal(1, #described)
		assert.same({ unknown = 1 }, described[1].units)
		assert.equal("E", described[1].heading)
	end)

	it("remembers an army that went out of sight, with where, when and which way, for five minutes", function()
		add(7, THUD, 2000, 1000, 50)
		add(1, TOWER, 2000, 1000)
		pass(11)
		assert.same({}, groups:describeRemembered())
		units = {}
		pass(1)
		local remembered =
			{ x = 2550, z = 1000, units = { corthud = 7 }, metal = 980, heading = "E", speed = 50, last_seen = 11 }
		assert.same({}, groups:describe())
		assert.same({ remembered }, groups:describeRemembered())
		pass(298)
		assert.equal(1, #groups:describeRemembered())
		pass(3)
		assert.same({}, groups:describeRemembered())
	end)

	it(
		"does not tell that a dot on radar is an enemy that it remembers, and forgets one that was seen to die",
		function()
			add(2, THUD, 2000, 1000)
			pass(1)
			units[101].def, units[102] = nil, nil
			pass(1)
			assert.same({ corthud = 2 }, groups:describeRemembered()[1].units)
			groups:forget(102)
			assert.same({ corthud = 1 }, groups:describeRemembered()[1].units)
			units[101].def = THUD
			pass(1)
			assert.same({}, groups:describeRemembered())
		end
	)

	it("gives eight groups at most", function()
		for i = 1, 12 do
			add(i, THUD, i * 3000, 1000)
		end
		pass(1)
		local described = groups:describe()
		assert.equal(8, #described)
		assert.equal(12 * 140, described[1].metal)
	end)

	it("warns of enemies on their way to a commander, once", function()
		add(13, THUD, 3000, 5000, 50)
		assert.same({}, pass(10)) -- 1500 away, and 1150 is what they come in 15 seconds, with their range
		local events = pass(20)
		assert.equal(1, #events)
		assert.same({ corthud = 13 }, events[1].enemies)
		assert.equal(1820, events[1].enemy_metal)
		assert.equal(1150, events[1].distance)
		assert.equal(1, events[1].unit_id)
	end)

	it("warns again when the threat has doubled, and after a calm", function()
		add(4, THUD, 5500, 5000)
		assert.equal(1, #pass(5))
		add(3, THUD, 5500, 5000)
		assert.equal(0, #pass(5))
		add(1, THUD, 5500, 5000)
		assert.equal(1, #pass(5))
		local kept = units
		units = {}
		pass(5)
		units = kept
		assert.equal(0, #pass(1))
		units = {}
		pass(20)
		units = kept
		assert.equal(1, #pass(1))
	end)

	it("leaves out a small pack, one that goes away, and one that the guards can take", function()
		add(2, THUD, 5500, 5000)
		assert.equal(0, #pass(5))
		units = {}
		add(13, THUD, 5500, 5000, 50)
		guards = 100
		assert.equal(0, #pass(12)) -- by now they are out of range
		guards = 0
		assert.equal(0, #pass(3))
	end)

	it("warns earlier for a damaged commander, and of losses to something unseen", function()
		commander.health = 0.6
		add(2, THUD, 5500, 5000)
		assert.equal(1, #pass(1))
		units = {}
		pass(20)
		commander.health = 0.45
		local events = pass(1)
		assert.equal(0.45, events[1].health)
		assert.is_nil(events[1].enemies)
		commander.health = 0.4
		assert.equal(0, #pass(1))
	end)
end)
