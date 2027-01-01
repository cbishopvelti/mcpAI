local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local ROCKET, HAMMER, TANK, FAST, GUN, PLANE = 1, 2, 3, 4, 5, 6
local INSERT, REMOVE, MOVE, FIGHT, ATTACK, SET_TARGET = 1, 2, 10, 16, 20, 34923
local META = 4
local TEAM, ENEMY = 3, 4

describe("MCP bridge units in a fight", function()
	local micro ---@type table
	local units ---@type table<integer, table>
	local messages ---@type table[]
	local events ---@type table[]
	local frame ---@type integer
	local leftAlone ---@type table<integer, boolean>
	local steadfast ---@type table<integer, boolean>

	---@param unitID integer
	---@param def integer
	---@param x number
	---@param fields table?
	local function add(unitID, def, x, fields)
		local unit = { def = def, x = x, z = 4000, team = TEAM, health = 1, queue = { { FIGHT, 0 } } }
		for key, value in pairs(fields or {}) do
			unit[key] = value
		end
		units[unitID] = unit
	end

	local function addEnemy(unitID, def, x, fields)
		add(unitID, def, x, fields)
		units[unitID].team = ENEMY
	end

	---@param turns integer?
	---@return table[] messages of the last turn
	local function steer(turns)
		for _ = 1, turns or 1 do
			messages = {}
			for _ = 1, 10 do
				frame = frame + 1
				micro:steer(function(unitID)
					return leftAlone[unitID] == true
				end, function(unitID)
					return steadfast[unitID] == true
				end, frame)
			end
		end
		return messages
	end

	---@param commandID integer
	---@return table[]
	local function sent(commandID)
		return table.filterArray(messages, function(message)
			return message.commandID == commandID
		end)
	end

	---@return table<integer, integer>
	local function getTargets()
		local targets = {}
		for _, message in ipairs(sent(SET_TARGET)) do
			for _, unitID in ipairs(message.unitIDs) do
				targets[unitID] = message.params[1]
			end
		end
		return targets
	end

	before_each(function()
		units, messages, events, leftAlone, frame = {}, {}, {}, {}, 3000
		steadfast = {}
		local ranges = { [ROCKET] = 475, [HAMMER] = 380, [TANK] = 350, [FAST] = 180, [GUN] = 430, [PLANE] = 700 }
		local function newDef(name, speed, health, moveState)
			return {
				name = name,
				speed = speed,
				health = health,
				metalCost = 100,
				moveState = moveState or 1,
				weapons = {},
			}
		end
		local defs = {
			[ROCKET] = newDef("armrock", 50, 720, 0),
			[HAMMER] = newDef("armham", 46, 1000, 0),
			[TANK] = newDef("armstump", 75, 1800),
			[FAST] = newDef("armflash", 101, 730),
			[GUN] = newDef("armllt", 0, 600),
			[PLANE] = newDef("armfig", 300, 100),
		}
		defs[PLANE].canFly = true
		local decode
		local env = SpecEnv.new({
			Game = { gameSpeed = 30, mapSizeX = 8000, mapSizeZ = 8000, armorTypes = { default = 0 } },
			CMD = { INSERT = INSERT, REMOVE = REMOVE, MOVE = MOVE, FIGHT = FIGHT, ATTACK = ATTACK, OPT_META = META },
			GameCMD = { UNIT_SET_TARGET = SET_TARGET },
			UnitDefs = defs,
			WeaponDefs = {},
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
					GetKind = function()
						return "combat"
					end,
					GetDamageByTarget = function()
						return 100, 0
					end,
					GetSurfaceRange = function(unitDef)
						return ranges[table.getKeyOf(defs, unitDef)]
					end,
				},
			},
			Spring = {
				GetTeamUnits = function(teamID)
					return table.filterArray(table.sortedKeys(units), function(unitID)
						return units[unitID].team == teamID
					end)
				end,
				GetTeamUnitsByDefs = function(teamID, unitDefIDs)
					return table.filterArray(table.sortedKeys(units), function(unitID)
						return units[unitID].team == teamID and table.contains(unitDefIDs, units[unitID].def)
					end)
				end,
				GetUnitIsDead = function()
					return false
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
				GetGameFrame = function()
					return frame, 0
				end,
				AreTeamsAllied = function(a, b)
					return a == b
				end,
				GetUnitDefID = function(unitID)
					return not units[unitID].isUnknown and units[unitID].def or nil
				end,
				GetUnitIsBeingBuilt = function(unitID)
					return units[unitID].isUnfinished or false
				end,
				GetUnitStates = function(unitID)
					local unit = units[unitID]
					return { movestate = unit.moveState or defs[unit.def].moveState, firestate = unit.fireState or 2 }
				end,
				GetUnitHealth = function(unitID)
					local most = defs[units[unitID].def].health
					return units[unitID].health * most, most
				end,
				GetUnitPosition = function(unitID)
					return units[unitID].x, 0, units[unitID].z
				end,
				GetGroundHeight = function()
					return 0
				end,
				GetUnitCurrentCommand = function(unitID, index)
					local command = units[unitID].queue[index]
					if command then
						return command[1], command[2], 70 + index, unpack(command, 3)
					end
				end,
				SendLuaRulesMsg = function(message)
					messages[#messages + 1] = decode(message)
				end,
			},
		})
		decode = SpecEnv.include(env, "modules/mcp_bridge/order_message.lua").Decode
		micro = SpecEnv.include(env, "modules/mcp_bridge/combat_micro.lua").new(TEAM, function(event)
			events[#events + 1] = event
		end)
	end)

	it("steps back from an enemy of shorter range that comes close", function()
		add(1, ROCKET, 1000)
		addEnemy(11, HAMMER, 1450)
		steer()
		assert.same({}, sent(INSERT))

		units[11].x = 1390
		steer()
		local step = sent(INSERT)[1]
		assert.same({ 1 }, step.unitIDs)
		assert.same({ 0, MOVE, META, 880, 0, 4000 }, step.params)
		assert.same({ "alt" }, step.options)
	end)

	it("ends the step once there is room, and lets it run until then", function()
		add(1, ROCKET, 1000, { queue = { { MOVE, META, 880, 0, 4000 }, { FIGHT, 0 } } })
		addEnemy(11, HAMMER, 1440)
		steer(1)
		assert.equal(1, #sent(INSERT)) -- the step may go on until 97% of the range
		steer(1)
		assert.same({}, messages)

		units[11].x = 1470
		steer()
		assert.same({ 71 }, sent(REMOVE)[1].params)
		assert.same({}, sent(INSERT))
	end)

	it("stands its ground against enemies that are much faster or reach as far", function()
		add(1, TANK, 1000)
		addEnemy(11, FAST, 1150)
		steer()
		assert.same({}, sent(INSERT))

		units[11].def = TANK
		steer()
		assert.same({}, sent(INSERT))
	end)

	it("leaves other orders, scripted units, and units told to hold alone", function()
		addEnemy(11, HAMMER, 1300)
		add(1, ROCKET, 1000, { queue = { { MOVE, 0, 2000, 0, 4000 } } })
		add(2, ROCKET, 1000, { queue = { { ATTACK, 0, 11 } } })
		add(3, ROCKET, 1000, { queue = { { ATTACK, 0, 11 }, { FIGHT, 0, 2000, 0, 4000 } } }) -- both by the client
		add(4, ROCKET, 1000, { queue = {} })
		add(5, ROCKET, 1000, { fireState = 0 })
		add(6, ROCKET, 1000)
		leftAlone[6] = true
		steer()
		assert.same({}, messages)

		-- the attack that the engine put in front of a fight that has begun
		units[3].queue[2] = { FIGHT, 0, 2000, 0, 4000, 900, 0, 4000 }
		steer()
		assert.same({ 3 }, sent(INSERT)[1].unitIDs)
	end)

	it("takes the default of a unit type for no order to hold", function()
		addEnemy(11, FAST, 1100)
		add(1, ROCKET, 1000, { moveState = 0 })
		units[11].def = HAMMER
		steer()
		assert.equal(1, #sent(INSERT))

		units[1].def, units[11].def = TANK, TANK
		units[1].health = 0.2 -- would pull back
		steer(3)
		assert.same({}, sent(INSERT))
	end)

	it("has units share a target, and not more of them than it takes", function()
		for unitID = 1, 4 do
			add(unitID, TANK, 1000)
		end
		addEnemy(11, TANK, 1300)
		addEnemy(12, TANK, 1300, { health = 100 / 1800 }) -- two volleys of 50 each
		steer()
		assert.same({ [1] = 12, [2] = 12, [3] = 11, [4] = 11 }, getTargets())
		steer()
		assert.same({}, getTargets())
	end)

	it("pulls a badly damaged unit back once", function()
		add(1, TANK, 1000, { health = 0.3 })
		addEnemy(11, TANK, 1300)
		steer()
		assert.equal(1, #sent(INSERT))

		units[1].queue = { { MOVE, META, 880, 0, 4000 }, { FIGHT, 0 } }
		units[1].x = 850
		steer(3)
		assert.equal(1, #sent(REMOVE))

		units[1].queue, units[1].x = { { FIGHT, 0 } }, 1000
		steer(3)
		assert.same({}, sent(INSERT))
	end)

	describe("against enemies that keep out of reach", function()
		before_each(function()
			add(1, HAMMER, 1000)
			add(2, HAMMER, 1100)
			addEnemy(11, ROCKET, 1500)
			add(21, GUN, 1200, { queue = {}, z = 6500 })
			add(22, GUN, 1000, { queue = {}, z = 5000 })
			add(23, GUN, 1300, { queue = {}, isUnfinished = true }) -- nearer, but towards the enemy
			steer()
		end)

		it("falls back to the nearest turret when it only loses", function()
			micro:onDamaged(1, HAMMER, 300, 11)
			steer(5)
			assert.same({}, sent(MOVE)) -- not yet
			steer(4)
			local move = sent(MOVE)[1]
			assert.same({ 1, 2 }, move.unitIDs)
			assert.same({ 1000, 0, 5000 }, move.params)
			assert.same({ "meta" }, move.options)
			assert.same({
				{
					event = "fell_back",
					count = 2,
					x = 1000,
					z = 4000,
					to_x = 1000,
					to_z = 5000,
					enemy = { name = "armrock", x = 1500, z = 4000 },
				},
			}, events)
			assert.is_true(micro:isAway(1))
			frame = frame + 15 * 30
			assert.is_false(micro:isAway(1))
		end)

		it("fights on when it destroys as much", function()
			micro:onDamaged(1, HAMMER, 300, 11)
			micro:onDamaged(11, ROCKET, 216, 2)
			steer(9)
			assert.same({}, sent(MOVE))
		end)

		it("leaves those that are to go through with it", function()
			steadfast[1] = true
			micro:onDamaged(1, HAMMER, 300, 11)
			steer(9)
			assert.same({ 2 }, sent(MOVE)[1].unitIDs)
		end)

		it("fights on when all are to go through with it", function()
			steadfast[1], steadfast[2] = true, true
			micro:onDamaged(1, HAMMER, 300, 11)
			steer(9)
			assert.same({}, sent(MOVE))
			assert.same({}, events)
		end)

		it("fights on while it gets closer", function()
			micro:onDamaged(1, HAMMER, 300, 11)
			for _ = 1, 12 do
				units[1].x, units[2].x = units[1].x + 15, units[2].x + 15
				steer()
				assert.same({}, sent(MOVE))
			end
		end)

		it("goes the other way without a turret", function()
			units[21], units[22] = nil, nil
			micro:onDamaged(1, HAMMER, 300, 11)
			steer(9)
			assert.same({ 100, 0, 4000 }, sent(MOVE)[1].params)
		end)
	end)

	it("pays no heed to aircraft and dots on radar", function()
		add(1, TANK, 1000)
		addEnemy(11, PLANE, 1100)
		addEnemy(12, HAMMER, 1100, { isUnknown = true })
		steer(12)
		assert.same({}, messages)
	end)
end)
