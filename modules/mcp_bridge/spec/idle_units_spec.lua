local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local BUILDER, FACTORY, TANK, GUN, PLANE, ARTILLERY = 1, 2, 3, 4, 5, 6
local FIGHT, REMOVE, GUARD, MOVE, REPAIR, ATTACK = 16, 2, 25, 10, 40, 20
local SHIFT, META = 32, 4
local TEAM, ENEMY = 3, 4
local HIDDEN_GUN = 50

describe("MCP bridge units without orders", function()
	local IdleUnits, idleUnits ---@type table, table
	local units ---@type table<integer, table>
	local messages, removed ---@type table[], table[]
	local told ---@type integer[]
	local env, decode ---@type table, function
	local standingBy ---@type table<integer, boolean>

	local function isStandingBy(unitID)
		return standingBy[unitID] == true
	end

	local limit ---@type number how far east units may go
	local function mayGo(_, x)
		return x <= limit
	end

	---@param from integer second
	---@param to integer
	local function run(from, to)
		for second = from, to do
			idleUnits:employBuilders(isStandingBy, mayGo, second * 30)
			idleUnits:employArmed(isStandingBy, mayGo, second * 30, function(unitID)
				told[#told + 1] = unitID
			end)
		end
	end

	---Has the units carry out the messages, as synced code would.
	local function obey()
		for _, message in ipairs(messages) do
			for _, unitID in ipairs(message.unitIDs) do
				units[unitID].queue = { { message.commandID, META } }
			end
		end
	end

	before_each(function()
		limit = math.huge
		units, messages, removed, told, standingBy = {}, {}, {}, {}, {}
		local kinds = { [BUILDER] = "builder", [FACTORY] = "factory" }
		env = SpecEnv.new({
			Game = { gameSpeed = 30, mapSizeX = 8000, mapSizeZ = 8000 },
			CMD = { FIGHT = FIGHT, MOVE = MOVE, REMOVE = REMOVE, GUARD = GUARD, OPT_META = META, OPT_INTERNAL = 8 },
			UnitDefs = {
				[BUILDER] = { name = "armck", speed = 40, canAssist = true },
				[FACTORY] = { name = "armlab", speed = 0, isFactory = true },
				[TANK] = { name = "armstump", speed = 80, maxWeaponRange = 350, metalCost = 200 },
				[ARTILLERY] = { name = "armart", speed = 60, maxWeaponRange = 700, metalCost = 150, moveState = 0 },
				[GUN] = { name = "armllt", speed = 0, maxWeaponRange = 430, metalCost = 90 },
				[PLANE] = { name = "armfig", speed = 300, maxWeaponRange = 700, metalCost = 80, canFly = true },
			},
			math = {
				bit_and = function(a, b)
					return math.floor(a / b) % 2 == 1 and b or 0
				end,
				distance2dSquared = function(x1, z1, x2, z2)
					return (x1 - x2) ^ 2 + (z1 - z2) ^ 2
				end,
			},
			includes = {
				["modules/mcp_bridge/unit_kinds.lua"] = {
					GetKind = function(unitDefID)
						return kinds[unitDefID] or "combat"
					end,
				},
				["modules/mcp_bridge/enemy_memory.lua"] = {
					Get = function(_, unitID)
						return unitID == HIDDEN_GUN and {} or nil
					end,
				},
				["modules/mcp_bridge/game_facts.lua"] = {
					IsExtractor = function()
						return false
					end,
				},
				["modules/unit_idle_states.lua"] = {
					IsIdle = function(unitID)
						return #units[unitID].queue == 0
					end,
				},
			},
			Spring = {
				GetTeamUnitsByDefs = function(teamID, unitDefIDs)
					return table.filterArray(table.sortedKeys(units), function(unitID)
						return units[unitID].team == teamID and table.contains(unitDefIDs, units[unitID].def)
					end)
				end,
				GetTeamUnits = function(teamID)
					return table.filterArray(table.sortedKeys(units), function(unitID)
						return units[unitID].team == teamID
					end)
				end,
				GetUnitsInCylinder = function(x, z, radius)
					return table.filterArray(table.sortedKeys(units), function(unitID)
						return (units[unitID].x - x) ^ 2 + (units[unitID].z - z) ^ 2 <= radius ^ 2
					end)
				end,
				GetUnitTeam = function(unitID)
					return units[unitID].team
				end,
				GetGaiaTeamID = function()
					return 9
				end,
				AreTeamsAllied = function(a, b)
					return a == b
				end,
				GetUnitDefID = function(unitID)
					return units[unitID] and units[unitID].def
				end,
				GetUnitIsBeingBuilt = function()
					return false
				end,
				GetUnitIsBuilding = function(unitID)
					return units[unitID].building
				end,
				GetUnitStates = function(unitID)
					return { movestate = units[unitID].moveState or 1 }
				end,
				GetUnitCommandCount = function(unitID)
					return #units[unitID].queue
				end,
				GetUnitCurrentCommand = function(unitID, index)
					local command = units[unitID].queue[index]
					if command then
						return command[1], command[2], 76 + index
					end
				end,
				GetUnitPosition = function(unitID)
					if not units[unitID] then
						return
					end
					return units[unitID].x, 10, units[unitID].z
				end,
				GetGroundHeight = function()
					return 10
				end,
				SendLuaRulesMsg = function(message)
					messages[#messages + 1] = decode(message)
				end,
				GiveOrderToUnit = function(...)
					removed[#removed + 1] = { ... }
				end,
			},
		})
		decode = SpecEnv.include(env, "modules/mcp_bridge/order_message.lua").Decode
		IdleUnits = SpecEnv.include(env, "modules/mcp_bridge/idle_units.lua")
		idleUnits = IdleUnits.new(TEAM)
	end)

	local function add(unitID, def, x, z, fields)
		units[unitID] = table.merge({ def = def, x = x, z = z, team = TEAM, queue = {} }, fields or {})
	end

	it("has a builder help the nearest factory at work, or else a builder", function()
		add(1, BUILDER, 1000, 1000)
		add(2, BUILDER, 1100, 1000, { queue = { { -7, 0 } }, building = 50 })
		add(3, FACTORY, 2000, 1000, { building = 51 })
		add(4, FACTORY, 1200, 1000) -- makes nothing
		run(1, 3)
		assert.same({}, messages)
		run(4, 4)
		assert.same(
			{ { teamID = TEAM, unitIDs = { 1 }, commandID = GUARD, params = { 3 }, options = { "meta" } } },
			messages
		)

		units[3].building = nil
		messages = {}
		run(5, 7)
		assert.same({ 2 }, messages[1].params)
	end)

	it("helps nobody and answers nothing where the unit may not go", function()
		add(1, BUILDER, 1000, 1000)
		add(2, TANK, 1000, 1000)
		add(3, FACTORY, 2000, 1000, { building = 51 })
		add(9, TANK, 2000, 1000, { team = ENEMY })
		limit = 1500
		run(1, 1)
		idleUnits:onHit(3, 9, 30)
		run(2, 4)
		assert.same({}, messages)
		limit = 2500
		run(5, 5)
		assert.equal(2, #messages)
	end)

	it("leaves alone builders that wait for a standing order, or that are far from any work", function()
		add(1, BUILDER, 1000, 1000)
		add(2, BUILDER, 6000, 1000)
		add(3, FACTORY, 2000, 1000, { building = 51 })
		standingBy[1] = true
		run(1, 9)
		assert.same({}, messages)
	end)

	it("still counts as idle one that helps, but not one with a client's order", function()
		add(1, BUILDER, 0, 0, { queue = { { REPAIR, 0 }, { GUARD, META } } })
		add(2, BUILDER, 0, 0, { queue = { { GUARD, 0 } } })
		add(3, TANK, 0, 0, { queue = { { FIGHT, META }, { MOVE, SHIFT } } })
		add(4, GUN, 0, 0, { queue = { { FIGHT, META } } })
		local free = {}
		for unitID = 1, 4 do
			free[unitID] = IdleUnits.IsFree(unitID, units[unitID].def)
			IdleUnits.MakeRoom(unitID)
		end
		assert.same({ true, false, false, false }, free)
		assert.same({ 1, REMOVE, { 77, 78 }, 0 }, removed[1])
		assert.is_nil(removed[3])
	end)

	it("has armed units near a hit fight who did it, and go back", function()
		add(1, TANK, 1000, 1000)
		add(2, TANK, 4000, 1000) -- too far away
		add(3, TANK, 1000, 1000, { moveState = 0 })
		add(4, TANK, 1000, 1000, { queue = { { MOVE, 0 } } })
		add(5, PLANE, 1000, 1000)
		add(6, ARTILLERY, 1000, 1000, { moveState = 0 }) -- as it was built
		add(8, FACTORY, 1500, 1000)
		add(9, TANK, 2000, 1000, { team = ENEMY })
		run(1, 1)
		idleUnits:onHit(8, 9, 30)
		run(2, 2)
		assert.equal(1, #messages)
		assert.same({ 1, 6 }, messages[1].unitIDs)
		assert.same({ 2000, 10, 1000 }, messages[1].params)
		obey()

		messages = {}
		units[1].x, units[1].queue = 1900, {}
		run(3, 11)
		messages = {}
		run(12, 20)
		assert.equal(1, #messages)
		assert.same({ 1000, 10, 1000 }, messages[1].params)
	end)

	it("remembers its place while the game has it attack, and lets no enemy draw it far from there", function()
		add(1, TANK, 1000, 1000)
		add(9, TANK, 2000, 1000, { team = ENEMY })
		run(1, 1)
		idleUnits:onHit(1, 9, 30)
		run(2, 2)
		units[1].x, units[1].queue = 2600, { { ATTACK, 0 }, { FIGHT, META } }
		messages = {}
		run(3, 3)
		assert.equal(1, #messages)
		assert.equal(MOVE, messages[1].commandID)
		assert.same({ 1000, 10, 1000 }, messages[1].params)
		idleUnits:onHit(1, 9, 90)
		run(4, 6)
		assert.equal(1, #messages)
	end)

	it("goes to what is hit when it does not see by whom, unless that is a building seen earlier", function()
		add(1, TANK, 1000, 1000)
		add(8, FACTORY, 1500, 1000)
		run(1, 1)
		idleUnits:onHit(8, HIDDEN_GUN, 30)
		run(2, 2)
		assert.same({}, messages)
		idleUnits:onHit(8, nil, 60)
		run(3, 3)
		assert.same({ 1500, 10, 1000 }, messages[1].params)
	end)

	it("answers no gun, plane or stronger enemy", function()
		add(1, TANK, 1000, 1000)
		add(7, GUN, 1800, 1000, { team = ENEMY })
		add(8, PLANE, 1000, 1200, { team = ENEMY })
		run(1, 1)
		idleUnits:onHit(1, 7, 30)
		idleUnits:onHit(1, 8, 30)
		run(2, 2)
		add(9, TANK, 1800, 1000, { team = ENEMY })
		add(10, TANK, 1800, 1000, { team = ENEMY })
		idleUnits:onHit(1, 9, 60)
		run(3, 3)
		assert.same({}, messages)
	end)

	it("tells of an army once each time that it has carried out its orders", function()
		add(1, TANK, 1000, 1000, { queue = { { MOVE, 0 } } })
		add(2, TANK, 1100, 1000, { queue = { { MOVE, 0 } } })
		run(1, 60)
		assert.same({}, told)
		units[1].queue = {}
		run(61, 63)
		units[2].queue = {}
		run(64, 90)
		assert.same({ 1, 2 }, told)
		units[1].queue = { { MOVE, 0 } }
		run(91, 91)
		units[1].queue = {}
		run(92, 99)
		assert.same({ 1, 2, 1 }, told)
	end)

	it("waits for a few new units, but not forever", function()
		for unitID = 1, 3 do
			add(unitID, TANK, 1000, 1000)
		end
		run(1, 20)
		assert.same({}, told)
		add(4, TANK, 1000, 1000)
		run(21, 21)
		assert.same({ 1, 2, 3, 4 }, told)
		add(5, TANK, 5000, 1000)
		run(22, 66)
		assert.equal(4, #told)
		run(67, 67)
		assert.equal(5, #told)
	end)
end)
