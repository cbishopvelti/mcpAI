local SpecEnv = VFS.Include("spec/support/spec_env.lua")
local BuildFunctions = VFS.Include("common/springUtilities/buildFunctions.lua")

local MY_TEAM, ENEMY_TEAM = 0, 1
local BUILDER, FACTORY, SOLAR, TANK, SILO = 1, 2, 3, 4, 5
local MAX_UNITS = 32000

local CMD = {
	MOVE = 10,
	PATROL = 15,
	FIGHT = 16,
	ATTACK = 20,
	GUARD = 25,
	REPAIR = 40,
	RECLAIM = 90,
	RESURRECT = 125,
	CAPTURE = 130,
	MANUALFIRE = 105,
	LOAD_UNITS = 75,
	UNLOAD_UNITS = 80,
	STOCKPILE = 100,
	STOP = 0,
	WAIT = 5,
	SELFD = 65,
	FIRE_STATE = 45,
	MOVE_STATE = 50,
	REPEAT = 115,
	ONOFF = 85,
	INSERT = 1,
	OPT_ALT = 128,
	OPT_INTERNAL = 8,
}
local WANT_CLOAK, STOP_PRODUCTION, PRIORITY = 37382, 37383, 34571

describe("MCP bridge orders", function()
	local orders ---@type table<string, fun(teamID: integer, params: table): table?, string?>
	local OrderMessage ---@type table
	local firstProduction ---@type table
	local given ---@type table[]
	local units ---@type table<integer, { team: integer, def: integer }>
	local blocked, frame, isBuilding ---@type boolean, integer, boolean
	local freeFrom ---@type integer nothing can be built west of it
	local groups ---@type table
	local lastSeen ---@type table? of any target out of sight
	local directlyOrdered ---@type integer[]
	local followed ---@type table[] what the groups heard of each order
	local interrupted ---@type string[] groups
	local missileState ---@type table
	local boundTo ---@type table<integer, number> how far east units may go
	local isCutOff ---@type table<integer, boolean> builders without a way to where they are to build
	local teamRules ---@type table<string, string>
	local env ---@type table
	local lastWish ---@type table of the last look at a way
	local waypoints ---@type number[][]?
	local checked ---@type table[] ways that were looked at
	local fleeing ---@type table<integer, true>
	local queue ---@type table[] what the simulation holds for every unit

	before_each(function()
		lastSeen = nil
		given, blocked, frame, queue, isBuilding = {}, false, 100, {}, false
		directlyOrdered, interrupted, freeFrom = {}, {}, 0
		followed = {}
		isCutOff, teamRules, boundTo = {}, {}, {}
		checked, fleeing, waypoints = {}, {}, nil
		groups = {
			getOrderable = function(_, name)
				if name == "army" then
					return { 13 }, 2
				end
				return nil, "There is no such group"
			end,
			mayGo = function(_, unitID, x, _, margin)
				return x <= (boundTo[unitID] or math.huge) + (margin or 0)
			end,
			findLastSeen = function(_, targetID)
				return targetID == 99 and lastSeen or nil
			end,
			onOrder = function(_, unitIDs, order)
				followed[#followed + 1] = { unitIDs, order.isTogether, order.isCommitted }
			end,
			getEvading = function() end,
			onDirectOrder = function(_, unitIDs)
				table.append(directlyOrdered, unitIDs)
				return interrupted
			end,
		}
		units = {
			[11] = { team = MY_TEAM, def = BUILDER },
			[12] = { team = MY_TEAM, def = FACTORY },
			[13] = { team = MY_TEAM, def = TANK },
			[14] = { team = MY_TEAM, def = SILO },
			[21] = { team = ENEMY_TEAM, def = TANK },
		}
		env = SpecEnv.new({
			CMD = CMD,
			GameCMD = { WANT_CLOAK = WANT_CLOAK, STOP_PRODUCTION = STOP_PRODUCTION, PRIORITY = PRIORITY },
			BAR = { Utilities = { GetFootprintSize = BuildFunctions.GetFootprintSize } },
			Game = {
				gameSpeed = 30,
				maxUnits = MAX_UNITS,
				mapSizeX = 4096,
				mapSizeZ = 2048,
				squareSize = 8,
				footprintScale = 2,
			},
			Script = {
				LuaUI = {
					McpGetSpots = function()
						return { metal = {}, geo = {} }
					end,
				},
			},
			UnitDefs = {
				[BUILDER] = { buildOptions = { SOLAR, FACTORY }, buildSpeed = 100 },
				[FACTORY] = {
					name = "armvp",
					buildOptions = { TANK },
					isFactory = true,
					xsize = 4,
					zsize = 4,
					customParams = {},
				},
				[SOLAR] = {
					name = "armsolar",
					buildOptions = {},
					xsize = 4,
					zsize = 4,
					extractsMetal = 0,
					customParams = {},
				},
				[TANK] = { name = "armstump", buildOptions = {}, canManualFire = true },
				[SILO] = { name = "armsilo", buildOptions = {} },
			},
			includes = {
				["modules/mcp_bridge/queries.lua"] = {},
				["modules/mcp_bridge/standing_orders/troops.lua"] = {},
				["modules/mcp_bridge/routes.lua"] = {
					NewPlan = function()
						return { ends = 0 }
					end,
					NoteEnd = function(plan)
						plan.ends = plan.ends + 1
					end,
					Check = function(_, plan, unitIDs, x, z, wish)
						checked[#checked + 1] = { x, z, wish.isQueued }
						lastWish = wish
						local detours = waypoints and { { unitIDs = unitIDs, waypoints = waypoints } } or {}
						return { length = plan.ends + 1 }, detours
					end,
				},
				["modules/mcp_bridge/flight.lua"] = {
					Watch = function(_, unitIDs)
						for _, unitID in ipairs(unitIDs) do
							fleeing[unitID] = true
						end
					end,
					Forget = function(unitIDs)
						for _, unitID in ipairs(unitIDs) do
							fleeing[unitID] = nil
						end
					end,
				},
				["modules/mcp_bridge/reach.lua"] = {
					Split = function(unitIDs)
						return table.filterArray(unitIDs, function(unitID)
							return not isCutOff[unitID]
						end),
							table.filterArray(unitIDs, function(unitID)
								return isCutOff[unitID]
							end)
					end,
				},
				["modules/mcp_bridge/unit_kinds.lua"] = {
					GetKind = function(unitDefID)
						return unitDefID == BUILDER and "builder" or "building"
					end,
				},
				["modules/mcp_bridge/missiles.lua"] = {
					Get = function(unitDefID)
						return unitDefID == SILO and { launchWith = "attack", isNuke = true, limit = 10 } or nil
					end,
					GetState = function()
						return missileState
					end,
					FindCover = function(_, x, z)
						return x == 700 and z == 800 and { armamd = 1 } or nil
					end,
				},
			},
			UnitDefNames = { armsolar = { id = SOLAR }, armstump = { id = TANK }, armvp = { id = FACTORY } },
			Spring = {
				GetTeamRulesParams = function()
					return teamRules
				end,
				GetGameFrame = function()
					return frame
				end,
				GetUnitTeam = function(unitID)
					return units[unitID] and units[unitID].team
				end,
				GetTeamUnits = function()
					return { 11, 12, 13 }
				end,
				GetUnitDefID = function(unitID)
					return units[unitID].def
				end,
				GetUnitCommands = function()
					return queue
				end,
				GetUnitsInCylinder = function()
					return {}
				end,
				GetFactoryCommands = function()
					return queue
				end,
				GetUnitIsBuilding = function()
					return isBuilding and 99 or nil
				end,
				GetUnitIsBeingBuilt = function()
					return false
				end,
				GetUnitIsDead = function(unitID)
					return units[unitID].isDead or false
				end,
				GetUnitPosition = function(unitID)
					if units[unitID] then
						return 1, 1, 1
					end
				end,
				GetFeaturePosition = function(featureID)
					return featureID == 5 and 1 or nil
				end,
				IsUnitAllied = function(unitID)
					return units[unitID].team == MY_TEAM
				end,
				GetGroundHeight = function()
					return 50
				end,
				Pos2BuildPos = function(_, x, y, z)
					return x - x % 16, y, z - z % 16
				end,
				TestBuildOrder = function(_, x)
					return (blocked or x < freeFrom) and 0 or 2
				end,
				SendLuaRulesMsg = function(message)
					local order = assert(OrderMessage.Decode(message))
					assert.equal(MY_TEAM, order.teamID)
					given[#given + 1] = { order.unitIDs, order.commandID, order.params, order.options }
				end,
			},
		})
		OrderMessage = SpecEnv.include(env, "modules/mcp_bridge/order_message.lua")
		orders = SpecEnv.include(env, "modules/mcp_bridge/orders.lua")
		firstProduction = SpecEnv.include(env, "modules/mcp_bridge/first_production.lua")
	end)

	it("warns of the way of a move, from where the orders before it end", function()
		checked = {}
		local result = orders.give_orders(MY_TEAM, {
			orders = {
				{ unit_ids = { 13 }, command = "move", x = 100, z = 200 },
				{ unit_ids = { 13 }, command = "fight", x = 300, z = 400, queue = true },
				{ unit_ids = { 13 }, command = "move", x = 500, z = 600, queue = true },
			},
		}, groups, {})
		assert.same({ length = 1 }, result.results[1].route)
		assert.is_nil(result.results[2].route)
		assert.same({ length = 3 }, result.results[3].route)
		assert.same({ { 100, 200, false }, { 500, 600, true } }, checked)

		-- scripts have it left out
		result =
			orders.give_orders(MY_TEAM, { orders = { { unit_ids = { 13 }, command = "move", x = 1, z = 2 } } }, groups)
		assert.is_nil(result.results[1].route)
	end)

	it("sends units around enemies, before what was ordered", function()
		waypoints = { { 7, 0, 8 }, { 9, 0, 10 } }
		local function giveOne(order)
			given = {}
			order.unit_ids = { 11 }
			return orders.give_orders(MY_TEAM, { orders = { order } }, groups, {}).results[1]
		end
		giveOne({ command = "move", x = 100, z = 200 })
		assert.same({
			{ { 11 }, CMD.MOVE, { 100, 50, 200 }, {} },
			{ { 11 }, CMD.INSERT, { -2, CMD.MOVE, 0, 7, 0, 8 }, { "alt" } },
			{ { 11 }, CMD.INSERT, { -2, CMD.MOVE, 0, 9, 0, 10 }, { "alt" } },
		}, given)
		assert.same({ false, false }, { lastWish.isShortest, lastWish.isWork })

		-- behind what the unit has, and in front of all that this order adds
		giveOne({ command = "build", name = "armsolar", x = 640, z = 640, count = 2, queue = true })
		assert.equal(4, #given)
		assert.same({ -3, CMD.MOVE, 0, 7, 0, 8 }, given[3][3])
		assert.is_true(lastWish.isWork)

		giveOne({ command = "move", x = 100, z = 200, shortest = true })
		assert.is_true(lastWish.isShortest)
		giveOne({ command = "fight", x = 100, z = 200 })
		assert.equal(1, #given)
		assert.is_false(giveOne({ command = "fight", x = 100, z = 200, shortest = true }).ok)
	end)

	it("has builders flee while they reclaim, until another order replaces that", function()
		local function giveOne(fields)
			local order = table.merge({ unit_ids = { 11 }, command = "reclaim", x = 1, z = 2, radius = 3 }, fields)
			return orders.give_orders(MY_TEAM, { orders = { order } }, groups).results[1]
		end
		assert.is_true(giveOne({ flee = true }).ok)
		assert.same({ [11] = true }, fleeing)
		giveOne({ command = "move", queue = true })
		assert.same({ [11] = true }, fleeing)
		giveOne({ command = "wait" })
		assert.same({ [11] = true }, fleeing)
		giveOne({})
		assert.same({}, fleeing)
		assert.is_false(giveOne({ command = "move", flee = true }).ok)
		assert.is_false(giveOne({ flee = 1 }).ok)
	end)

	local function give(order)
		local result = orders.give_orders(MY_TEAM, { orders = { order } }, groups)
		return assert(result).results[1]
	end

	it("takes them from a script, and tells it which units their group turns back", function()
		local Scripts = SpecEnv.include(env, "modules/mcp_bridge/scripts/runner.lua")
		local isScripted, events = false, {}
		env.Spring.GetTimer = function()
			return 0
		end
		env.Spring.DiffTimers = function()
			return 0
		end
		boundTo[13] = 500
		local scriptGroups = table.merge(groups, {
			canScript = function()
				return true
			end,
			isScripted = function()
				return isScripted
			end,
			setScripted = function(_, _, value)
				isScripted = value
			end,
			getScripted = function()
				return { 11, 13 }
			end,
			onScriptOrder = function() end,
			callTogether = function() end,
			isAway = function()
				return false
			end,
		})
		local library = { checkSave = function() end, save = function() end, addRecords = function() end }
		local scripts = Scripts.new(MY_TEAM, scriptGroups, library)
		scripts:connect(function(event)
			events[#events + 1] = event.text
		end)
		local result, err = scripts:run({
			group = "army",
			name = "test",
			code = [[
				give_orders({ command = "attack", target_id = 21 })
				give_orders({ command = "build", unit_ids = { 11 }, name = "armsolar", x = 640, z = 640 })
				local results = give_orders({ command = "move", x = 1000, z = 1 })
				tell(#results[1].kept_back .. " kept back: " .. results[1].kept_back[1])
				wait(1)]],
		})
		assert.is_nil(err)
		assert.is_nil(result.problem)
		assert.equal(3, #given)
		assert.same({ "1 kept back: 13" }, events)
		assert.same({}, directlyOrdered) -- else the script would lose its units
		given = {}
		scripts:onReturned("army", { 13 })
		assert.same({ { { 13 }, CMD.MOVE, { 1000, 50, 1 }, {} } }, given)
	end)

	describe("with a building under construction", function()
		local sites ---@type table<integer, integer>

		before_each(function()
			sites = { [11] = 30 }
			units[15] = { team = MY_TEAM, def = BUILDER }
			units[30] = { team = MY_TEAM, def = SOLAR }
			env.Spring.GetTeamUnits = function()
				return { 11, 12, 13, 15, 30 }
			end
			env.Spring.GetUnitIsBuilding = function(unitID)
				return sites[unitID]
			end
			env.Spring.GetUnitIsBeingBuilt = function(unitID)
				return unitID == 30, 0.604
			end
			env.Spring.GetUnitBuildFacing = function()
				return 0
			end
			env.Spring.GetUnitPosition = function(unitID)
				return units[unitID] and 160, 50, 160
			end
			env.Spring.GetUnitCommands = function(unitID)
				return unitID == 15 and queue or {}
			end
			env.Spring.GetUnitsInCylinder = function(x, _, radius)
				return units[30] and math.abs(x - 160) <= radius and { 30 } or {}
			end
		end)

		local function move(unitIDs)
			return give({ unit_ids = unitIDs, command = "move", x = 1, z = 1 }).abandoned
		end

		it("warns of an order that leaves it unfinished", function()
			local site = { { unit_id = 30, name = "armsolar", build_progress = 0.6 } }
			assert.same(site, move({ 11 }))
			assert.same(site, give({ unit_ids = { 11 }, command = "stop" }).abandoned)
			assert.same(
				site,
				give({ unit_ids = { 11 }, command = "build", name = "armsolar", x = 640, z = 640 }).abandoned
			)
			assert.is_nil(move({ 13 }))
			assert.is_nil(give({ unit_ids = { 11 }, command = "move", x = 1, z = 1, queue = true }).abandoned)
			assert.is_nil(give({ unit_ids = { 11 }, command = "repeat", enabled = true }).abandoned)
			units[30].def = TANK
			env.UnitDefs[TANK].speed = 50
			assert.is_nil(move({ 11 }))
		end)

		it("does not of a builder that goes on because it cannot reach the new place", function()
			isCutOff[11] = true
			local result = give({ unit_ids = { 11, 15 }, command = "build", name = "armsolar", x = 640, z = 640 })
			assert.same({ 11 }, result.cannot_reach)
			assert.is_nil(result.abandoned)
		end)

		it("does not when another builder goes on with it", function()
			sites[15] = 30
			assert.is_nil(move({ 11 }))
			assert.is_table(move({ 11, 15 }))
			queue = { { id = CMD.REPAIR, params = { 30 } }, { id = CMD.GUARD, params = { 11 } } }
			assert.is_table(move({ 11 })) -- the other one follows it
			frame = frame + 300 -- until the new orders show in the queues
			sites[15] = nil
			queue = { { id = -SOLAR, params = { 160, 50, 160, 0 } } }
			assert.is_nil(move({ 11 }))
		end)

		it("warns once in a call, and not of what the call itself sees to", function()
			local away = { unit_ids = { 11 }, command = "move", x = 1, z = 1 }
			local function giveAll(list)
				return assert(orders.give_orders(MY_TEAM, { orders = list }, groups)).results
			end
			local results = giveAll({ away, away })
			assert.is_table(results[1].abandoned)
			assert.is_nil(results[2].abandoned)
			results = giveAll({ away, { unit_ids = { 15 }, command = "repair", target_id = 30 } })
			assert.is_nil(results[1].abandoned)
		end)

		local function build(unitIDs, x, params)
			local order = { unit_ids = unitIDs, command = "build", name = "armsolar", x = x, z = 160 }
			return give(table.merge(order, params or {}))
		end

		it("goes on with it instead of beginning a second one near there", function()
			sites = {}
			local result = build({ 11 }, 300, { facing = 2, count = 2 })
			assert.same({ 30 }, result.resumed)
			assert.same({ 160, 160 }, result.places[1])
			assert.same({ 160, 50, 160, 0 }, given[1][3])
			assert.equal(2, given[2][3][4])
			assert.is_nil(build({ 11 }, 640).resumed)
		end)

		it("goes on with it right after its builder was told to stop, and not while that one finishes it", function()
			local away = { unit_ids = { 11 }, command = "move", x = 1, z = 1 }
			assert.is_nil(build({ 15 }, 160).resumed)
			away.finish_first = true
			give(away)
			assert.is_nil(build({ 15 }, 160).resumed)
			away.finish_first = nil
			give(away)
			assert.same({ 30 }, build({ 15 }, 160).resumed)
		end)

		it("goes on with it when its own builder is told again, without a warning", function()
			local result = build({ 11 }, 160)
			assert.same({ 30 }, result.resumed)
			assert.is_nil(result.abandoned)
			assert.is_nil(build({ 11 }, 160, { queue = true }).resumed)
			assert.is_nil(build({ 11 }, 160, { finish_first = true }).resumed)
		end)

		it("leaves it to another builder that is at it, unless there is no other place", function()
			assert.is_nil(build({ 15 }, 160).resumed)
			blocked = true
			assert.same({ 30 }, build({ 15 }, 160).resumed)
			isCutOff[15] = true
			assert.is_false(build({ 15 }, 160).ok)
		end)

		it("has the units finish it first when told to", function()
			local order = { unit_ids = { 11 }, command = "build", name = "armsolar", x = 640, z = 640, count = 2 }
			order.finish_first = true
			assert.is_nil(give(order).abandoned)
			assert.same({ "finish" }, given[1][4])
			assert.same({ "shift" }, given[2][4])
			order.queue = true
			assert.is_false(give(order).ok)
		end)
	end)

	it(
		"passes on that units are to go together, or to go through with it, and refuses it where it means nothing",
		function()
			local order = { unit_ids = { 13 }, command = "fight", x = 1, z = 1, together = true }
			give(order)
			order.command, order.together, order.commit = "attack", nil, true
			give(order)
			give({ unit_ids = { 13 }, command = "stop" })
			assert.same({ { { 13 }, true, false }, { { 13 }, false, true }, { { 13 } } }, followed)
			order.together = true
			assert.matches("together goes with fight, move only", give(order).error)
			order.together, order.commit = nil, 1
			assert.matches("commit must be true or false", give(order).error)
		end
	)

	it("tells which units will be turned back before they get there", function()
		boundTo[13] = 500
		local units13 = { unit_ids = { 11, 13 }, command = "move", x = 600, z = 1 }
		assert.same({ 13 }, give(units13).kept_back)
		units13.x = 500
		assert.is_nil(give(units13).kept_back)
		boundTo[11] = 500
		env.UnitDefs[BUILDER].buildDistance = 150
		local order = { unit_ids = { 11 }, command = "build", name = "armsolar", x = 640, z = 160 }
		assert.is_nil(give(order).kept_back)
		order.x = 800
		assert.same({ 11 }, give(order).kept_back)
	end)

	it("gives a priority to the units that build, and refuses one that the game lacks", function()
		local result = give({ unit_ids = { 11, 12, 13 }, command = "priority", state = "low" })
		assert.same({ ok = true, units = 2 }, result)
		assert.same({ { { 11, 12 }, PRIORITY, { 0 }, {} } }, given)
		assert.matches("low instead", give({ unit_ids = { 11 }, command = "priority", state = "high" }).error)
		assert.matches("state must be", give({ unit_ids = { 11 }, command = "priority" }).error)
		assert.is_false(give({ unit_ids = { 13 }, command = "priority", state = "low" }).ok)
	end)

	it("replaces the queue unless told to append", function()
		give({ unit_ids = { 13 }, command = "move", x = 100, z = 200 })
		give({ unit_ids = { 13 }, command = "fight", x = 100, z = 200, queue = true })
		assert.same({ { 13 }, CMD.MOVE, { 100, 50, 200 }, {} }, given[1])
		assert.same({ { 13 }, CMD.FIGHT, { 100, 50, 200 }, { "shift" } }, given[2])
	end)

	it("turns each kind of target into the engine's params", function()
		local cases = {
			{ { command = "attack", target_id = 21 }, CMD.ATTACK, { 21 } },
			{ { command = "attack", x = 1, z = 2 }, CMD.ATTACK, { 1, 50, 2 } },
			{ { command = "reclaim", feature_id = 5 }, CMD.RECLAIM, { 5 + MAX_UNITS } },
			{ { command = "reclaim", x = 1, z = 2, radius = 300 }, CMD.RECLAIM, { 1, 50, 2, 300 } },
			{ { command = "unload", x = 1, z = 2 }, CMD.UNLOAD_UNITS, { 1, 50, 2, 100 } },
			{ { command = "fire_state", state = "hold_fire" }, CMD.FIRE_STATE, { 0 } },
			{ { command = "repeat", enabled = true }, CMD.REPEAT, { 1 } },
			{ { command = "cloak", enabled = false }, WANT_CLOAK, { 0 } },
			{ { command = "stop" }, CMD.STOP, {} },
		}
		for i, case in ipairs(cases) do
			case[1].unit_ids = { 13 }
			assert.is_true(give(case[1]).ok)
			assert.equal(case[2], given[i][2])
			assert.same(case[3], given[i][3])
		end
	end)

	it("leaves out builders that have no way to the place, and fails when none has", function()
		units[15] = { team = MY_TEAM, def = BUILDER }
		isCutOff[15] = true
		local order = { unit_ids = { 11, 15 }, command = "build", name = "armsolar", x = 160, z = 160 }
		local result = give(order)
		assert.equal(1, result.units)
		assert.same({ 15 }, result.cannot_reach)
		assert.same({ 11 }, given[1][1])
		isCutOff[11] = true
		assert.matches("cannot get to 160, 160", give(order).error)
		assert.equal(1, #given)
	end)

	it("refuses a building that the match does not allow", function()
		teamRules["unitdef_blocked_" .. SOLAR] = "no_wind"
		local order = { unit_ids = { 11 }, command = "build", name = "armsolar", x = 160, z = 160 }
		assert.equal("This match does not let you make armsolar", give(order).error)
		teamRules = { ["builder_blocked_" .. BUILDER .. "_" .. SOLAR] = "tech" }
		assert.equal("None of these units can build armsolar", give(order).error)
		assert.same({}, given)
	end)

	it("says whether a missile is ready for a launch, and which known anti-nukes cover the target", function()
		missileState = { ready = 0, wanted = 10, progress = 0.4 }
		local result = give({ unit_ids = { 14 }, command = "attack", x = 700, z = 800 })
		assert.same({
			ok = true,
			units = 1,
			launch = { ready = 0, next_progress = 0.4, covered_by = { armamd = 1 } },
		}, result)
		missileState = { ready = 2, wanted = 10, progress = 0.4 }
		assert.same({ ready = 2 }, give({ unit_ids = { 14 }, command = "attack", x = 1, z = 2 }).launch)
		assert.is_nil(give({ unit_ids = { 13 }, command = "attack", x = 700, z = 800 }).launch)
	end)

	it("sets how many missiles to keep, within what the unit holds", function()
		assert.is_true(give({ unit_ids = { 14 }, command = "stockpile", count = 0 }).ok)
		assert.same({ { { 14 }, CMD.STOCKPILE, { 0 }, {} } }, given)
		assert.equal(
			"armsilo keeps at most 10 missiles",
			give({ unit_ids = { 14 }, command = "stockpile", count = 11 }).error
		)
		assert.is_false(give({ unit_ids = { 14 }, command = "stockpile" }).ok)
		assert.equal(
			"Unit 13 (armstump) keeps no missiles",
			give({ unit_ids = { 14, 13 }, command = "stockpile", count = 1 }).error
		)
		assert.same({}, directlyOrdered)
	end)

	it("refuses a dgun order to units without such a weapon, which the engine would drop", function()
		assert.is_true(give({ unit_ids = { 14, 13 }, command = "dgun", x = 1, z = 2 }).ok)
		assert.is_truthy(give({ unit_ids = { 14 }, command = "dgun", x = 1, z = 2 }).error:find("attack", 1, true))
	end)

	it("skips units that have died and says which", function()
		units[14] = { team = MY_TEAM, def = TANK, isDead = true }
		local result = give({ unit_ids = { 99, 13, 14, 21 }, command = "stop" })
		assert.same({ ok = true, units = 1, skipped = { 99, 14, 21 } }, result)
		assert.same({ { { 13 }, CMD.STOP, {}, {} } }, given)
	end)

	it("tells units to wait or to carry on, and leaves their queue alone", function()
		give({ unit_ids = { 13 }, command = "wait" })
		give({ unit_ids = { 13 }, command = "wait", enabled = false, queue = true })
		assert.is_false(give({ unit_ids = { 13 }, command = "wait", enabled = "no" }).ok)
		assert.same({ { { 13 }, CMD.WAIT, { 1 }, {} }, { { 13 }, CMD.WAIT, { 0 }, {} } }, given)
	end)

	it("clears what a factory produces when it is told to stop", function()
		assert.equal(2, give({ unit_ids = { 12, 13 }, command = "stop" }).units)
		assert.same({
			{ { 12 }, CMD.WAIT, { 0 }, {} },
			{ { 12 }, STOP_PRODUCTION, {}, {} },
			{ { 13 }, CMD.STOP, {}, {} },
		}, given)
	end)

	it("puts an urgent unit behind the one under construction, also in a factory that waits", function()
		local function produce()
			given = {}
			give({ unit_ids = { 12 }, command = "produce", name = "armstump", first = true })
			return given
		end
		local function insertAt(position)
			return { { 12 }, CMD.INSERT, { position, -TANK, 136 }, { "alt", "ctrl" } }
		end
		assert.same({ insertAt(0) }, produce())
		isBuilding = true
		assert.same({ insertAt(1) }, produce())
		queue = { { id = CMD.WAIT, params = {} } }
		assert.same({ { { 12 }, CMD.WAIT, { 0 }, {} }, insertAt(1), { { 12 }, CMD.WAIT, { 1 }, {} } }, produce())
	end)

	it("gives a build order to the units that can carry it out, on the build grid", function()
		local result =
			give({ unit_ids = { 11, 13 }, command = "build", name = "armsolar", x = 112, z = 208, facing = 2 })
		assert.same({ ok = true, units = 1, places = { { 112, 208 } } }, result)
		assert.same({ { 11 }, -SOLAR, { 112, 50, 208, 2 }, {} }, given[1])
	end)

	it("builds on the nearest legal place, within the radius", function()
		freeFrom = 200
		local order = { unit_ids = { 11 }, command = "build", name = "armsolar", x = 160, z = 160 }
		assert.same({ { 208, 160 } }, give(order).places)
		order.radius = 30
		local result = give(order)
		assert.is_false(result.ok)
		assert.is_string(result.error)
		assert.is_nil(result.places)
		assert.equal(1, #given)
	end)

	it("puts several buildings side by side, and replaces the queue only with the first", function()
		local result =
			give({ unit_ids = { 11 }, command = "build", name = "armsolar", x = 160, z = 160, count = 3, radius = 40 })
		assert.equal(3, #result.places)
		assert.same({}, given[1][4])
		assert.same({ "shift" }, given[2][4])
		for i, place in ipairs(result.places) do
			for other = i + 1, 3 do
				local distance =
					math.max(math.abs(place[1] - result.places[other][1]), math.abs(place[2] - result.places[other][2]))
				assert.is_true(distance >= 32)
			end
		end
	end)

	it("notes what a new factory is to make, and refuses what it cannot", function()
		local function order(name, produce)
			return give({ unit_ids = { 11 }, command = "build", name = name, x = 160, z = 160, then_produce = produce })
		end
		local result = order("armvp", { { name = "armstump", count = 5 }, { name = "armstump" } })
		assert.is_true(result.ok)
		local x, z = unpack(result.places[1])
		assert.same(
			{ { name = "armstump", count = 5 }, { name = "armstump", count = 1 } },
			firstProduction.Take(MY_TEAM, "armvp", x, z)
		)
		assert.is_true(order("armvp", { { name = "armstump" } }).ok)
		assert.is_true(order("armvp").ok)
		assert.is_nil(firstProduction.Take(MY_TEAM, "armvp", x, z))

		assert.matches("no factory", order("armsolar", { { name = "armstump" } }).error)
		assert.matches("cannot produce armsolar", order("armvp", { { name = "armsolar" } }).error)
		assert.matches("count must be", order("armvp", { { name = "armstump", count = 0 } }).error)
		assert.matches("then_produce must be", order("armvp", {}).error)
	end)

	it("builds as many as fit", function()
		local result =
			give({ unit_ids = { 11 }, command = "build", name = "armsolar", x = 160, z = 160, count = 20, radius = 40 })
		assert.is_true(result.ok)
		assert.equal(#given, #result.places)
		assert.is_true(#given > 1 and #given < 20)
	end)

	describe("queueing buildings", function()
		---@return boolean isThere whether the building goes exactly where it was wanted
		local function build(x, queued)
			local result =
				give({ unit_ids = { 11 }, command = "build", name = "armsolar", x = x, z = 160, queue = queued })
			return result.places[1][1] == x and result.places[1][2] == 160
		end

		it("keeps clear of a building in the queue", function()
			queue = { { id = -SOLAR, params = { 160, 50, 160, 0 } } }
			assert.is_false(build(176, true))
			assert.is_true(build(320, true))
		end)

		it("remembers an order that the queue does not show yet, for a moment", function()
			build(160, false)
			assert.is_false(build(160, true))
			frame = frame + 300
			assert.is_true(build(160, true))
		end)

		it("accepts a place again when the order replaces the queue that holds it", function()
			queue = { { id = -SOLAR, params = { 320, 50, 160, 0 } } }
			assert.is_true(build(320, false))
			assert.is_false(build(320, true))
			assert.is_true(build(480, true))
		end)

		it("forgets what a later order replaced", function()
			build(160, false)
			give({ unit_ids = { 11 }, command = "stop" })
			assert.is_true(build(160, true))
		end)
	end)

	it("adds up the factory's steps to the count asked for", function()
		give({ unit_ids = { 12 }, command = "produce", name = "armstump", count = 47 })
		local steps = { [""] = 1, shift = 5, ctrl = 20 }
		local total = 0
		for _, order in ipairs(given) do
			assert.equal(-TANK, order[2])
			total = total + steps[order[4][1] or ""]
		end
		assert.equal(47, total)
	end)

	it("refuses a bad order without giving anything", function()
		for _, order in ipairs({
			{ unit_ids = { 21 }, command = "stop" },
			{ unit_ids = { 21, 99 }, command = "stop" },
			{ unit_ids = {}, command = "stop" },
			{ unit_ids = { 13 }, command = "dance" },
			{ unit_ids = { 13 }, command = "move", x = 5000, z = 1 },
			{ unit_ids = { 13 }, command = "move", x = 1 },
			{ unit_ids = { 13 }, command = "attack", target_id = 11 },
			{ unit_ids = { 13 }, command = "attack", target_id = 99 },
			{ unit_ids = { 13 }, command = "reclaim", feature_id = 6 },
			{ unit_ids = { 13 }, command = "fire_state", state = "angry" },
			{ unit_ids = { 13 }, command = "repeat" },
			{ unit_ids = { 13 }, command = "build", name = "armsolar", x = 1, z = 1 },
			{ unit_ids = { 11 }, command = "build", name = "nothing", x = 1, z = 1 },
			{ unit_ids = { 11 }, command = "build", name = "armsolar", x = 1, z = 1, count = 21 },
			{ unit_ids = { 11 }, command = "produce", name = "armsolar" },
			{ unit_ids = { 12 }, command = "produce", name = "armstump", count = 101 },
			"stop",
		}) do
			local result = give(order)
			assert.is_false(result.ok)
			assert.is_string(result.error)
		end
		assert.same({}, given)
	end)

	it("attacks a target that is out of sight where it was last seen, and says where that is", function()
		lastSeen = { x = 300.5, z = 400, frame = frame - 90, isBuilding = false }
		local result = give({ unit_ids = { 13 }, command = "attack", target_id = 99 })
		assert.is_true(result.ok)
		assert.same({ x = 300, z = 400, seconds_ago = 3 }, result.last_seen)
		assert.same({ 99 }, given[1][3])
		assert.is_false(give({ unit_ids = { 11 }, command = "capture", target_id = 99 }).ok)
	end)

	it("orders a group, and says how many of it retreat", function()
		local result = give({ group = "army", command = "move", x = 100, z = 200 })
		assert.same({ ok = true, units = 1, retreating = 2 }, result)
		assert.same({ 13 }, given[1][1])
		assert.is_false(give({ group = "navy", command = "stop" }).ok)
		assert.is_false(give({ group = "army", unit_ids = { 13 }, command = "stop" }).ok)
	end)

	it("lets an order override what a group does, but not a state or a failed order", function()
		give({ unit_ids = { 13 }, command = "repeat", enabled = true })
		give({ unit_ids = { 13 }, command = "move" })
		assert.same({}, directlyOrdered)
		give({ unit_ids = { 13 }, command = "stop" })
		assert.same({ 13 }, directlyOrdered)
	end)

	it("tells which groups have the units back, and which do not", function()
		interrupted = { "army" }
		local function order(command)
			return give({ unit_ids = { 13 }, command = command, x = 1, z = 1 })
		end
		assert.same({ ok = true, units = 1, returns_to = { "army" } }, order("move"))
		assert.same({ ok = true, units = 1, taken_from = { "army" } }, order("patrol"))
	end)

	it("carries on with the other orders after a bad one", function()
		local result = orders.give_orders(MY_TEAM, {
			orders = {
				{ unit_ids = { 21 }, command = "stop" },
				{ unit_ids = { 13 }, command = "stop" },
			},
		}, groups)
		assert.is_false(assert(result).results[1].ok)
		assert.is_true(assert(result).results[2].ok)
		assert.equal(1, #given)
	end)

	it("gives nothing before the game starts", function()
		frame = 0
		local result, err =
			orders.give_orders(MY_TEAM, { orders = { { unit_ids = { 13 }, command = "stop" } } }, groups)
		assert.is_nil(result)
		assert.is_string(err)
		assert.same({}, given)
	end)
end)
