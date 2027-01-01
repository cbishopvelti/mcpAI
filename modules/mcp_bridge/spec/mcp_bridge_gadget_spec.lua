local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local HUMAN_TEAM, RED, BLUE, GAIA = 0, 1, 2, 3
local BUILDER, TANK, TURRET, FACTORY, SILO = 1, 2, 3, 4, 5
local NUKE = 7
local FIRE_STATE = 45
local DEATHS = { Reclaimed = -11, ConstructionDecay = -12, FactoryCancel = -13, KilledByLua = -14, SelfD = -15 }

describe("MCP Bridge gadget", function()
	local gadget ---@type table<string, any>
	local callins ---@type table<string, boolean> whether each is in force
	local seats ---@type McpSeat[]
	local requests ---@type McpRequest[]
	local delivered ---@type table[]
	local units ---@type table<integer, { team: integer, def: integer, seenBy: table<integer, boolean> }>
	local idle ---@type table<integer, boolean>
	local readAs ---@type integer? the team that CallAsTeam runs for
	local given ---@type table[]
	local ordered ---@type table[]
	local hasSpots ---@type boolean
	local frame ---@type integer
	local players ---@type table<integer, { spectator: boolean, team: integer }>
	local env ---@type table
	local syncActions ---@type table<string, function>
	local stockpileTargets ---@type table[]
	local toUnsynced ---@type table[]
	local mayWrite ---@type integer
	local library ---@type table<string, McpLibraryScript>
	local records ---@type table<string, table<string, integer>>[]
	local runningShown ---@type table[]
	local stops ---@type table[]
	local runID ---@type string
	local loadTold ---@type McpLoad?
	local rulesParams ---@type table<string, string?> of all teams, as a saved game keeps them
	local receive ---@type function
	local losses ---@type table[] what the loss watch finds next
	local lostUnitIDs ---@type integer[] that the loss watch was told of
	local importedArmies ---@type table?
	local forgotten ---@type integer[]
	local threats ---@type table<integer, table[]> by team, what its commander watch finds next
	local steered ---@type table<integer, integer> turns by team, and the units that were hit
	local employed ---@type integer[] teams whose turrets were told to look for work
	local madeRoom ---@type integer[]
	local metalIncome ---@type number?
	local isArmyNews ---@type boolean?
	local hits ---@type integer[][] own units and who hit them
	local registered ---@type integer? which commands UnitCommand hears of
	local counted ---@type integer[][] team and how many actions of its client

	local function start(isSynced)
		gadget, callins, syncActions, stockpileTargets, toUnsynced = {}, {}, {}, {}, {}
		library, records, runningShown, stops = {}, {}, {}, {}
		losses, lostUnitIDs, importedArmies, forgotten = {}, {}, nil, {}
		threats, employed, madeRoom, hits, counted, steered = {}, {}, {}, {}, {}, {}
		metalIncome = nil
		env = SpecEnv.new({
			gadget = gadget,
			gadgetHandler = {
				IsSyncedCode = function()
					return isSynced
				end,
				AddSyncAction = function(_, name, action)
					syncActions[name] = action
				end,
				RegisterProjectile = function() end,
				RegisterUnitCommand = function(_, commandID)
					registered = commandID
				end,
				RemoveCallIn = function(_, name)
					callins[name] = false
				end,
				UpdateCallIn = function(_, name)
					callins[name] = true
				end,
			},
			CallAsTeam = function(access, func, ...)
				readAs = access.read
				local results = { pcall(func, ...) }
				readAs = nil
				assert(results[1], results[2])
				return unpack(results, 2)
			end,
			Script = {
				LuaUI = setmetatable({
					McpTake = function(load)
						loadTold = load
						local taken = requests
						requests = {}
						return seats, taken, stops, runID
					end,
					McpGetScript = function(name)
						return library[name]
					end,
					McpCheckScript = function() end,
					McpSaveScript = function(name, description, code)
						library[name] = { name = name, description = description, code = code, isEnabled = true }
					end,
					McpListScripts = function()
						return { { name = "raid" } }
					end,
					McpRecordScripts = function(changes)
						records[#records + 1] = changes
					end,
					McpShowScripts = function(running)
						runningShown = running
					end,
					McpGetSpots = function()
						return hasSpots and {} or nil
					end,
					McpDeliver = function(clientID, message, seatID)
						delivered[#delivered + 1] = { clientID = clientID, message = message, seatID = seatID }
					end,
				}, {
					__call = function()
						return seats ~= nil
					end,
				}),
			},
			CMD = {
				WAIT = 5,
				REPAIR = 40,
				STOCKPILE = 100,
				ANY = 0xF00D,
				FIGHT = 16,
				ATTACK = 20,
				AREA_ATTACK = 21,
				MANUALFIRE = 105,
			},
			GG = {
				McpSetStockpileTarget = function(...)
					stockpileTargets[#stockpileTargets + 1] = { ... }
				end,
			},
			SendToUnsynced = function(...)
				toUnsynced[#toUnsynced + 1] = { ... }
			end,
			WeaponDefs = {
				[NUKE] = {
					stockpile = true,
					stockpileTime = 3600,
					manualFire = true,
					targetable = 1,
					customParams = { stockpilelimit = 10 },
				},
			},
			Game = { gameSpeed = 30, squareSize = 8, envDamageTypes = DEATHS, mapSizeX = 100, mapSizeZ = 100 },
			UnitDefs = {
				[BUILDER] = { name = "armck" },
				[TANK] = { name = "armstump", speed = 80 },
				[TURRET] = { name = "armllt", speed = 0 },
				[SILO] = { name = "armsilo", speed = 0, weapons = { { weaponDef = NUKE } } },
				[FACTORY] = { name = "armvp", isFactory = true, xsize = 12, zsize = 12 },
			},
			UnitDefNames = { cormex = { isMex = true }, corlab = {}, corak = {} },
			includes = {
				["modules/mcp_bridge/queries.lua"] = {
					get_summary = function(teamID)
						return { team_id = teamID, readAs = readAs, idle_builders = { 11 }, idle_factories = {} }
					end,
					fail = function()
						return nil, "Not visible"
					end,
					explode = function()
						error("boom")
					end,
				},
				["modules/mcp_bridge/game_facts.lua"] = {
					IsExtractor = function(unitDef)
						return unitDef.isMex == true
					end,
					ReadAttacker = function(_, attackerID, _, attackerTeam)
						return attackerID, attackerTeam
					end,
					GetResource = function(teamID)
						if metalIncome and teamID ~= HUMAN_TEAM then
							return 800, 1000, 0, metalIncome
						end
					end,
				},
				["modules/mcp_bridge/demand.lua"] = {
					Describe = function()
						return { { builds = "armllt" } }
					end,
				},
				["modules/mcp_bridge/opening.lua"] = {
					Describe = function(teamID)
						return { team = teamID }
					end,
				},
				["modules/mcp_bridge/orders.lua"] = {
					give_orders = function(teamID, params)
						idle[params.orders[1].unit_ids[1]] = nil
						ordered[#ordered + 1] = { teamID = teamID, orders = params.orders }
						local results = {}
						for i in ipairs(params.orders) do
							results[i] = { ok = params.orders[i].command ~= "nonsense" }
						end
						return { results = results }
					end,
				},
				["modules/mcp_bridge/action_count.lua"] = {
					Send = function(teamID, count)
						counted[#counted + 1] = { teamID, count }
					end,
				},
				["modules/mcp_bridge/unit_kinds.lua"] = {
					GetKind = function(unitDefID)
						return ({ [BUILDER] = "builder", [FACTORY] = "factory" })[unitDefID] or "combat"
					end,
					NeedsOrders = function(unitDefID)
						return unitDefID == BUILDER or unitDefID == FACTORY
					end,
				},
				["modules/mcp_bridge/enemy_groups.lua"] = {
					new = function(teamID)
						return {
							look = function()
								assert.equal(teamID, readAs)
							end,
							getVisible = function() end,
							export = function()
								return { [77] = { unitID = 77 } }
							end,
							import = function(_, armies)
								importedArmies = armies
							end,
							forget = function(_, unitID)
								forgotten[#forgotten + 1] = unitID
							end,
							describeRemembered = function()
								return {}
							end,
							describe = function()
								return { { metal = teamID } }
							end,
						}
					end,
				},
				["modules/mcp_bridge/strength.lua"] = {
					GetArmy = function() end,
					Assess = function(teamID, _, x, z)
						assert.equal(teamID, readAs)
						return { advantage = 1.5, enemies = { armstump = x == 10 and z == 20 and 1 or 0 } }
					end,
				},
				["modules/mcp_bridge/commander_watch.lua"] = {
					new = function(teamID)
						return {
							check = function()
								local found = threats[teamID] or {}
								threats[teamID] = nil
								return found
							end,
						}
					end,
				},
				["modules/mcp_bridge/loss_watch.lua"] = {
					new = function(teamID)
						return {
							check = function()
								local found = teamID == RED and losses or {}
								losses = teamID == RED and {} or losses
								return found
							end,
							onDestroyed = function(_, unitID)
								lostUnitIDs[#lostUnitIDs + 1] = unitID
							end,
						}
					end,
				},
				["modules/mcp_bridge/combat_micro.lua"] = {
					new = function(teamID)
						return {
							steer = function()
								assert.equal(teamID, readAs)
								steered[teamID] = (steered[teamID] or 0) + 1
							end,
							onDamaged = function(_, unitID)
								steered[#steered + 1] = unitID
							end,
							isAway = function()
								return false
							end,
						}
					end,
				},
				["modules/mcp_bridge/turrets.lua"] = {
					Employ = function(teamID)
						employed[#employed + 1] = teamID
					end,
					MakeRoom = function(unitID)
						madeRoom[#madeRoom + 1] = unitID
					end,
				},
				["common/stateCommandIDs.lua"] = { [FIRE_STATE] = true },
				["modules/mcp_bridge/order_names.lua"] = { GetCurrent = function() end },
				["modules/mcp_bridge/build_sites.lua"] = {},
				["modules/mcp_bridge/build_places.lua"] = {
					GetSpotOccupant = function() end,
					GetTeamBuildSites = function()
						return {}
					end,
					FindClaim = function() end,
					IsRemembered = function()
						return false
					end,
				},
				["modules/mcp_bridge/idle_units.lua"] = {
					IsFree = function(unitID)
						return idle[unitID] == true
					end,
					MakeRoom = function(unitID)
						madeRoom[#madeRoom + 1] = unitID
					end,
					new = function(teamID)
						return {
							employBuilders = function()
								employed[#employed + 1] = teamID
							end,
							employArmed = function(_, isStandingBy, _, _, tell)
								if isArmyNews and teamID == RED and not isStandingBy(12) then
									isArmyNews = false
									tell(12)
								end
							end,
							onHit = function(_, unitID, attackerID)
								hits[#hits + 1] = { unitID, attackerID }
							end,
						}
					end,
				},
			},
			Spring = {
				Log = function() end,
				GetTeamList = function()
					return { HUMAN_TEAM, RED, BLUE, GAIA }
				end,
				GetTeamRulesParam = function(teamID, name)
					return rulesParams[teamID .. name]
				end,
				SetTeamRulesParam = function(teamID, name, value, access)
					assert.same({ private = true }, access)
					rulesParams[teamID .. name] = value
				end,
				SendLuaRulesMsg = function(message)
					receive = receive or SpecEnv.include(env, "modules/mcp_bridge/kept_state.lua").NewReceiver()
					receive(message, function()
						return true
					end)
				end,
				GetConfigInt = function()
					return mayWrite
				end,
				GetTimer = function()
					return 0
				end,
				DiffTimers = function()
					return 0
				end,
				GetUnitHealth = function()
					return 1, 1
				end,
				GetLocalPlayerID = function()
					return 0
				end,
				GetPlayerList = function()
					return table.sortedKeys(players)
				end,
				GetPlayerInfo = function(playerID)
					local player = players[playerID]
					return "Name", true, player.spectator, player.team
				end,
				GetTeamInfo = function(teamID)
					return teamID, 0, false, teamID == RED or teamID == BLUE, "Cortex", teamID
				end,
				GetTeamLuaAI = function()
					return ""
				end,
				GetAIInfo = function(teamID)
					if teamID == RED or teamID == BLUE then
						return 0, "Name", 0, isSynced and "SYNCED_NOSHORTNAME" or "NullAI"
					end
				end,
				GetTeamAllyTeamID = function(teamID)
					return teamID + 10
				end,
				GetGaiaTeamID = function()
					return GAIA
				end,
				AreTeamsAllied = function(a, b)
					return a == b
				end,
				GetGameFrame = function()
					return frame, 0
				end,
				GetTeamResources = function()
					return 500, 1000
				end,
				GetTeamUnitsByDefs = function(teamID, unitDefIDs)
					local ids = {}
					for unitID, unit in pairs(units) do
						if unit.team == teamID and table.contains(unitDefIDs, unit.def) then
							ids[#ids + 1] = unitID
						end
					end
					return ids
				end,
				GetUnitTeam = function(unitID)
					return units[unitID] and units[unitID].team
				end,
				GetUnitDefID = function(unitID)
					local unit = units[unitID]
					return (not readAs or readAs == unit.team or unit.seenBy[readAs]) and unit.def or nil
				end,
				IsUnitInLos = function(unitID, allyTeamID)
					return units[unitID].seenBy[allyTeamID - 10] == true
				end,
				GetUnitIsDead = function()
					return false
				end,
				GetUnitPosition = function(unitID)
					local unit = units[unitID]
					if not readAs or readAs == unit.team or unit.seenBy[readAs] or unit.isOnRadar then
						return 10.6, 0, 20.2
					end
				end,
				GetUnitsInCylinder = function()
					return { 12 }
				end,
				GetUnitIsBeingBuilt = function()
					return false
				end,
				GetAllUnits = function()
					return table.sortedKeys(units)
				end,
				IsPosInLos = function()
					return false
				end,
				IsPosInAirLos = function(x, _, _, allyTeamID)
					return x == 500 and allyTeamID == BLUE + 10
				end,
				GetGroundHeight = function()
					return 100
				end,
				GetUnitStockpile = function()
					return 2, 8, 0.5
				end,
				GetProjectileTarget = function()
					return 103, { 500, 100, 600 }
				end,
				GetProjectilePosition = function()
					return 500, 2000, 400
				end,
				GetFactoryCommands = function(unitID)
					return units[unitID].factoryQueue
				end,
				GetUnitCurrentCommand = function(unitID)
					return units[unitID].order
				end,
				GiveOrderToUnitArray = function(...)
					given[#given + 1] = { ... }
				end,
			},
		})
		SpecEnv.include(env, "modules/mcp_bridge/gadgets/api_mcp_bridge.lua")
		if gadget.Initialize then
			gadget:Initialize()
		end
	end

	---@return table<integer, string[]> names of the events that each client got
	local function eventsByClient()
		for second = 1, 70 do
			gadget:GameFrame(frame + second * 30)
		end
		local events = {}
		for _, delivery in ipairs(delivered) do
			local list = table.ensureTable(events, delivery.clientID)
			for _, event in ipairs(delivery.message.events or {}) do
				list[#list + 1] = event.event
			end
		end
		return events
	end

	before_each(function()
		seats = { { seatID = 1, teamID = RED, clientID = 51 }, { seatID = 2, teamID = BLUE, clientID = 52 } }
		requests, delivered, idle, given, ordered = {}, {}, {}, {}, {}
		frame, mayWrite = 3000, 1
		runID, loadTold, rulesParams, receive = "first", nil, {}, nil
		players = { [0] = { spectator = false, team = HUMAN_TEAM } }
		units = {
			[11] = { team = RED, def = BUILDER, seenBy = {} },
			[12] = { team = RED, def = TANK, seenBy = { [BLUE] = true } },
			[21] = { team = BLUE, def = TANK, seenBy = {} },
			[31] = { team = GAIA, def = TANK, seenBy = { [RED] = true } },
		}
	end)

	describe("in unsynced code", function()
		it("answers each request as the client's team, with a result or a reason", function()
			start(false)
			for id, method in ipairs({ "get_summary", "fail", "explode", "missing" }) do
				requests[id] = { clientID = 52, teamID = BLUE, id = id, method = method, params = {} }
			end
			gadget:Update()
			local summary = {
				team_id = BLUE,
				readAs = BLUE,
				idle_builders = { 11 },
				idle_factories = {},
				enemy_groups = { { metal = BLUE } },
				remembered_armies = {},
				lost_extractors = {},
				demand = { { builds = "armllt" } },
			}
			assert.same({
				clientID = 52,
				message = { type = "response", id = 1, ok = true, result = summary },
			}, delivered[1])
			assert.equal("Not visible", delivered[2].message.error)
			for i = 2, 4 do
				assert.equal(i, delivered[i].message.id)
				assert.is_false(delivered[i].message.ok)
				assert.is_string(delivered[i].message.error)
			end
		end)

		it("counts the orders of a client that the game could carry out", function()
			start(false)
			local function give(...)
				local orders = {}
				for i, command in ipairs({ ... }) do
					orders[i] = { unit_ids = { 12 }, command = command }
				end
				requests =
					{ { clientID = 51, teamID = RED, id = 1, method = "give_orders", params = { orders = orders } } }
				gadget:Update()
			end
			give("move", "nonsense", "fight")
			give("nonsense")
			assert.same({ { RED, 2 } }, counted)
		end)

		it("runs scripts, also through a reload of LuaUI, unless the player forbids new ones", function()
			local function request(method, params)
				requests = { { clientID = 51, teamID = RED, id = 1, method = method, params = params or {} } }
				gadget:Update()
				return table.remove(delivered).message
			end
			start(false)
			gadget:Update()
			assert.is_true(request("set_group", { group = "army", add = { 12 } }).ok)
			local script = { group = "army", name = "hold", code = "while true do wait(1) end" }
			assert.is_true(request("run_script", script).ok)
			local before = seats
			seats = nil
			gadget:Update()
			seats = before
			gadget:GameFrame(frame + 1)
			local list = request("list_scripts").result
			assert.equal("army", list.running[1].group)
			assert.equal("raid", list.library[1].name)
			assert.is_true(list.may_write)
			assert.equal(script.code, request("list_scripts", { name = "hold" }).result.code)
			assert.is_false(request("list_scripts", { name = "nope" }).ok)
			mayWrite = 0
			assert.matches("does not let you", request("run_script", script).error)
			assert.is_true(request("stop_script", { group = "army" }).ok)
			assert.is_true(request("run_script", { group = "army", name = "hold" }).ok)
		end)

		it("shows the player what runs, stops it for them, and records the outcome", function()
			start(false)
			gadget:Update()
			requests = {
				{
					clientID = 51,
					teamID = RED,
					id = 1,
					method = "set_group",
					params = { group = "army", add = { 12 } },
				},
				{
					clientID = 51,
					teamID = RED,
					id = 2,
					method = "run_script",
					params = { group = "army", name = "hold", code = "while true do wait(1) end" },
				},
			}
			gadget:Update()
			gadget:GameFrame(30)
			assert.equal(RED, runningShown[1].teamID)
			assert.equal("hold", runningShown[1].script)
			stops = { { teamID = RED, group = "army" }, { teamID = BLUE, group = "army" } }
			gadget:Update()
			stops = {}
			gadget:GameFrame(60)
			assert.same({}, runningShown)
			gadget:GameOver({ RED })
			assert.equal(1, records[#records].hold.runs)
			assert.equal(1, (records[#records].hold.won or 0) + (records[#records].hold.lost or 0))
		end)

		it("shows nothing of a team the player has no right to, whatever LuaUI asks", function()
			local function isRefused(teamID)
				start(false)
				seats = { { seatID = 1, teamID = teamID, clientID = 51 } }
				requests = { { clientID = 51, teamID = teamID, id = 1, method = "get_summary", params = {} } }
				gadget:Update()
				return not table.remove(delivered).message.ok
			end
			assert.is_false(isRefused(HUMAN_TEAM))
			assert.is_false(isRefused(RED))
			assert.is_true(isRefused(GAIA))
			players[0].spectator = true
			assert.is_true(isRefused(HUMAN_TEAM))
			assert.is_false(isRefused(RED))
			players[1] = { spectator = false, team = 5 }
			assert.is_true(isRefused(RED))
		end)

		it("listens to the game only while a client has a team", function()
			seats = {}
			start(false)
			gadget:Update()
			assert.is_false(callins.UnitDamaged)
			seats = { { seatID = 1, teamID = RED, clientID = 51 } }
			gadget:Update()
			assert.is_true(callins.UnitDamaged)
			seats = nil -- LuaUI is gone
			gadget:Update()
			assert.is_false(callins.UnitDamaged)
		end)

		it("tells a client of an army without orders, unless it has got some by then", function()
			start(false)
			gadget:Update()
			idle[12], isArmyNews = true, true
			assert.same({ "army_idle" }, eventsByClient()[51])
			delivered, isArmyNews, frame = {}, true, frame + 2130
			gadget:GameFrame(frame - 30)
			idle[12] = nil
			assert.same({}, eventsByClient()[51])
		end)

		it("tells a client of metal that piles up", function()
			start(false)
			gadget:Update()
			metalIncome = 10
			frame = 3600
			assert.is_true(table.contains(eventsByClient()[51], "metal_piling_up"))
		end)

		it("tells a client at once that its commander is in danger", function()
			start(false)
			gadget:Update()
			frame = 990
			gadget:GameFrame(990)
			delivered = {}
			frame = 1020
			threats[RED] = { { event = "commander_threatened", unit_id = 11, enemy_metal = 1820 } }
			gadget:GameFrame(1020)
			assert.equal(1, #delivered)
			assert.equal(51, delivered[1].clientID)
			assert.equal(1820, delivered[1].message.events[1].enemy_metal)
			assert.same({ { metal = RED } }, delivered[1].message.summary.enemy_groups)
		end)

		it("tells a client at once that an army is losing", function()
			start(false)
			gadget:Update()
			frame = 990
			gadget:GameFrame(990)
			delivered, frame = {}, 1020
			losses = { { event = "heavy_losses", group = "army", lost = 0.25 } }
			gadget:GameFrame(1020)
			assert.equal(1, #delivered)
			assert.equal(0.25, delivered[1].message.events[1].lost)
		end)

		it("keeps the turrets of AIs at work, and leaves the player's own to the game", function()
			start(false)
			seats = { { seatID = 1, teamID = RED, clientID = 51 }, { seatID = 2, teamID = HUMAN_TEAM, clientID = 52 } }
			gadget:Update()
			gadget:GameFrame(30)
			assert.same({ RED, RED }, employed)
		end)

		it("steers the fights of AIs, and not those of the player", function()
			start(false)
			seats = { { seatID = 1, teamID = RED, clientID = 51 }, { seatID = 2, teamID = HUMAN_TEAM, clientID = 52 } }
			gadget:Update()
			gadget:GameFrame(31)
			gadget:GameFrame(32)
			assert.equal(2, steered[RED])
			assert.is_nil(steered[HUMAN_TEAM])
		end)

		it("tells each team only its own events, and those of enemies that it sees", function()
			start(false)
			gadget:Update()
			gadget:UnitDamaged(12, TANK, RED)
			gadget:UnitFinished(21, TANK, BLUE)
			gadget:UnitDestroyed(12, TANK, RED)
			gadget:UnitDestroyed(21, TANK, BLUE)
			gadget:UnitEnteredLos(12, RED, BLUE + 10, TANK)
			gadget:UnitEnteredLos(31, GAIA, RED + 10, TANK)
			assert.same({
				[51] = { "under_attack", "unit_destroyed" },
				[52] = { "unit_finished", "enemy_destroyed", "unit_destroyed", "enemy_spotted" },
			}, eventsByClient())
		end)

		it("goes on with updates after the start of a match that the client was there for", function()
			frame = 0
			start(false)
			gadget:Update()
			gadget:GameFrame(1)
			gadget:UnitFinished(21, TANK, BLUE)
			assert.same({ [51] = { "game_start" }, [52] = { "game_start", "unit_finished" } }, eventsByClient())
		end)

		it("tells a client that comes just after the start of it, and a later one its first news at once", function()
			frame = 60
			start(false)
			gadget:Update()
			gadget:GameFrame(90)
			assert.equal("game_start", delivered[1].message.events[1].event)

			delivered, frame = {}, 9000
			start(false)
			gadget:Update()
			gadget:UnitDestroyed(12, TANK, RED)
			gadget:GameFrame(9030)
			assert.equal("unit_destroyed", delivered[1].message.events[1].event)
		end)

		describe("with a planned opening", function()
			local function plan(steps)
				requests =
					{ { clientID = 51, teamID = RED, id = 1, method = "plan_opening", params = { steps = steps } } }
				gadget:Update()
				return table.remove(delivered).message
			end

			before_each(function()
				frame = 0
				start(false)
				idle[11] = true
				hasSpots = true
				gadget:Update()
			end)

			it("gives it in the first moment, with the units of the team's faction, and says so", function()
				local steps = {
					{ name = "armmex", count = 3 },
					{ name = "armlab", dx = 50, then_produce = { { name = "armpw", count = 2 } } },
				}
				assert.is_true(plan(steps).ok)
				gadget:GameFrame(0)
				assert.same({}, ordered)
				hasSpots = false
				gadget:GameFrame(1)
				assert.same({}, ordered)
				hasSpots = true
				gadget:GameFrame(2)
				assert.equal(1, #ordered)
				local first, second = unpack(ordered[1].orders)
				assert.equal("cormex", first.name)
				assert.same({ 11 }, first.unit_ids)
				assert.equal(2000, first.radius)
				assert.is_false(first.queue)
				assert.equal("corlab", second.name)
				assert.equal(60.6, second.x)
				assert.is_true(second.queue)
				assert.same({ { name = "corak", count = 2 } }, second.then_produce)
				gadget:GameFrame(30)
				assert.equal(1, #ordered)
				local told
				for _, delivery in ipairs(delivered) do
					told = delivery.clientID == 51 and delivery or told
				end
				assert.same({ done = 2 }, told.message.opening.planned)
				assert.same({ { RED, 2 } }, counted)
			end)

			it("leaves a builder alone that has orders by then", function()
				plan({ { name = "armmex" } })
				idle[11] = nil
				gadget:GameFrame(2)
				idle[11] = true
				gadget:GameFrame(3)
				assert.same({}, ordered)
			end)

			it("refuses a bad plan, and one that comes too late", function()
				assert.is_false(plan({}).ok)
				assert.is_false(plan({ { count = 2 } }).ok)
				assert.is_false(plan({ { name = "armlab", then_produce = { 5 } } }).ok)
				frame = 1800
				assert.matches("under way", plan({ { name = "armmex" } }).error)
			end)
		end)

		describe("with a factory that is finished", function()
			local PRODUCE = { { name = "armck", count = 2 }, { name = "armstump" } }

			before_each(function()
				start(false)
				units[41] = { team = RED, def = FACTORY, seenBy = {} }
				idle[41] = true
			end)

			local function finish()
				gadget:Update()
				gadget:UnitFinished(41, FACTORY, RED)
				gadget:GameFrame(frame + 30)
			end

			it("tells the client at once that it has nothing to make", function()
				finish()
				assert.equal("unit_idle", delivered[1].message.events[2].event)
				assert.same({}, ordered)
			end)

			it("has it make what the client planned for it, once", function()
				gadget:Update()
				local firstProduction = SpecEnv.include(env, "modules/mcp_bridge/first_production.lua")
				firstProduction.Plan(RED, "armvp", 10, 20, PRODUCE)
				finish()
				assert.same({
					{
						teamID = RED,
						orders = {
							{ unit_ids = { 41 }, command = "produce", name = "armck", count = 2 },
							{ unit_ids = { 41 }, command = "produce", name = "armstump" },
						},
					},
				}, ordered)
				assert.same({}, delivered)
				gadget:UnitFinished(41, FACTORY, RED)
				assert.equal(1, #ordered)
			end)

			it("keeps the plan in a saved game, and drops it with the client", function()
				gadget:Update()
				SpecEnv.include(env, "modules/mcp_bridge/first_production.lua").Plan(RED, "armvp", 10, 20, PRODUCE)
				gadget:GameFrame(300)
				frame = 900
				local before = env.GG
				start(false)
				assert.are_not.equal(before, env.GG)
				finish()
				assert.equal(1, #ordered)

				SpecEnv.include(env, "modules/mcp_bridge/first_production.lua").Plan(RED, "armvp", 10, 20, PRODUCE)
				seats = {}
				gadget:Update()
				seats = { { seatID = 9, teamID = RED, clientID = 51 } }
				finish()
				assert.equal(1, #ordered)
			end)
		end)

		it("keeps an error of one team from the updates of the others, and from its own later ones", function()
			start(false)
			gadget:Update()
			local deliver = env.Script.LuaUI.McpDeliver
			env.Script.LuaUI.McpDeliver = function(clientID, ...)
				if clientID == 51 then
					error("boom")
				end
				deliver(clientID, ...)
			end
			assert.is_nil(eventsByClient()[51])
			assert.is_table(eventsByClient()[52])
			env.Script.LuaUI.McpDeliver = deliver
			frame = frame + 70 * 30
			gadget:UnitFinished(12, TANK, RED)
			assert.same({ "unit_finished" }, eventsByClient()[51])
		end)

		describe("with a missile silo", function()
			before_each(function()
				units[13] = { team = RED, def = SILO, seenBy = {} }
				start(false)
				gadget:Update()
			end)

			---@return table[] events of the missiles that the client got, without their time
			local function missileEvents(clientID)
				for second = 1, 50 do
					gadget:GameFrame(frame + second * 30)
				end
				local events = {}
				for _, delivery in ipairs(delivered) do
					for _, event in ipairs(delivery.clientID == clientID and delivery.message.events or {}) do
						event.frame, event.time = nil, nil
						if event.event:find("missile") or event.event:find("nuke") then
							events[#events + 1] = event
						end
					end
				end
				return events
			end

			local function fly(height)
				syncActions.mcpMissileLaunched(nil, 900, 13, SILO, RED, 500, 600)
				units[21].seenBy[RED] = true
				gadget:UnitDestroyed(21, TANK, BLUE, 13, SILO, RED, NUKE)
				syncActions.mcpMissileEnded(nil, 900, 500, height, 600)
			end

			it("tells when a missile is ready, but not when one leaves", function()
				gadget:StockpileChanged(13, SILO, RED, 1, 1, 2)
				gadget:StockpileChanged(13, SILO, RED, 1, 2, 1)
				gadget:StockpileChanged(12, TANK, RED, 1, 0, 1)
				assert.same(
					{ { event = "missile_ready", unit_id = 13, name = "armsilo", ready = 2 } },
					missileEvents(51)
				)
			end)

			it("follows a missile until it lands, with what the team saw it destroy", function()
				fly(110)
				assert.same({
					{
						event = "missile_launched",
						unit_id = 13,
						name = "armsilo",
						target_x = 500,
						target_z = 600,
						ready = 2,
					},
					{
						event = "missile_result",
						result = "landed",
						unit_id = 13,
						name = "armsilo",
						x = 500,
						z = 600,
						destroyed = { armstump = 1 },
					},
				}, missileEvents(51))
			end)

			it("says that a missile was stopped in the air, and warns the enemy of it without a place", function()
				fly(2000)
				assert.equal("intercepted", missileEvents(51)[2].result)
				local enemyEvents = missileEvents(52)
				assert.same({ event = "enemy_nuke_launched", count = 1 }, enemyEvents[1])
				assert.equal("enemy_nuke_result", enemyEvents[2].event)
				assert.equal("intercepted", enemyEvents[2].result)
			end)
		end)

		it("reports an enemy that comes back into sight only after a while, and a building only once", function()
			start(false)
			gadget:Update()
			units[21].seenBy = { [RED] = true }
			units[22] = { team = BLUE, def = TURRET, seenBy = { [RED] = true } }
			local function countSpotted()
				delivered = {}
				gadget:UnitEnteredLos(21, BLUE, RED + 10, TANK)
				gadget:UnitEnteredLos(22, BLUE, RED + 10, TURRET)
				return #eventsByClient()[51]
			end
			assert.equal(2, countSpotted())
			frame = frame + 100 * 30
			assert.equal(0, countSpotted())
			frame = frame + 180 * 30
			assert.equal(1, countSpotted())
		end)

		it("names an attacker that the team sees or remembers, and no other", function()
			start(false)
			gadget:Update()
			units[32] = { team = BLUE, def = TURRET, seenBy = { [RED] = true } }
			gadget:UnitEnteredLos(32, BLUE, RED + 10, TURRET)
			local function hitBy(attackerID, attackerTeam)
				delivered = {}
				seats = { { seatID = seats[1].seatID + 1, teamID = RED, clientID = 51 } }
				gadget:Update()
				gadget:UnitDamaged(12, TANK, RED, 5, false, 1, 1, attackerID, nil, attackerTeam)
				eventsByClient()
				for _, delivery in ipairs(delivered) do
					for _, event in ipairs(delivery.message.events) do
						if event.event == "under_attack" then
							return event
						end
					end
				end
			end
			units[32].seenBy = {}
			assert.same({ { unit_id = 32, name = "armllt", x = 10, z = 20 } }, hitBy(32, BLUE).attackers)
			local unseen = hitBy(21, BLUE)
			assert.is_nil(unseen.attackers)
			assert.same({ { 12, 32 }, { 12, 21 } }, hits)
			assert.same({ E = 50 }, unseen.unknown_attacker)
			units[21].isOnRadar = true
			assert.same({ { unit_id = 21, name = "unknown", x = 10, z = 20 } }, hitBy(21, BLUE).attackers)
			units[21].seenBy = { [RED] = true }
			assert.equal(21, hitBy(21, BLUE).attackers[1].unit_id)
			assert.is_nil(hitBy(11, RED).attackers)
			assert.is_nil(hitBy(nil, nil).unknown_attacker)
		end)

		it("sums up a fight that the client steers, with the metal that both sides lost", function()
			start(false)
			env.UnitDefs[TANK].metalCost, env.UnitDefs[TURRET].metalCost = 200, 90
			env.WeaponDefs[8] = { type = "Cannon", customParams = {} }
			env.Spring.GetUnitIsBeingBuilt = function(unitID)
				return unitID == 14, unitID == 14 and 0.5 or 1
			end
			units[14] = { team = RED, def = TURRET, seenBy = {} }
			units[22] = { team = BLUE, def = TANK, seenBy = { [RED] = true } }
			units[23] = { team = BLUE, def = TANK, seenBy = { [RED] = true } }
			requests =
				{ { clientID = 51, teamID = RED, id = 1, method = "set_updates", params = { micro_seconds = 60 } } }
			gadget:Update()
			gadget:UnitDamaged(12, TANK, RED, 5, false, 8, 1, 21, nil, BLUE)
			gadget:GameFrame(frame + 30)
			delivered = {}
			gadget:UnitDamaged(12, TANK, RED, 5, false, 8, 1, 21, nil, BLUE)
			gadget:UnitDestroyed(14, TURRET, RED, 21, TANK, BLUE, 8)
			gadget:UnitDestroyed(22, TANK, BLUE, 12, TANK, RED, 8)
			gadget:UnitDestroyed(23, TANK, BLUE, nil, nil, nil, DEATHS.Reclaimed)
			gadget:GameFrame(frame + 6 * 30)
			local events = {}
			for _, delivery in ipairs(delivered) do
				for _, event in ipairs(delivery.clientID == 51 and delivery.message.events or {}) do
					events[event.event] = event
				end
			end
			assert.is_nil(events.under_attack)
			assert.is_nil(events.unit_destroyed)
			assert.equal(1, events.enemy_destroyed.count)
			local fight = events.fight
			assert.same({ 45, 200 }, { fight.metal_lost, fight.metal_killed })
			assert.same({ armllt = 1 }, fight.lost)
			assert.same({ armstump = 1 }, fight.killed)
			assert.same({ ["E plasma"] = 50 }, fight.unknown_attacker)
			assert.same({ 1.5, { armstump = 1 } }, { fight.advantage, fight.enemies })
		end)

		it("lists an extractor that an enemy destroyed in the summary, also after loading a saved game", function()
			local function getLost()
				delivered = {}
				requests = { { clientID = 51, teamID = RED, id = 1, method = "get_summary", params = {} } }
				gadget:Update()
				return delivered[1].message.result.lost_extractors
			end
			start(false)
			env.UnitDefs[TURRET].isMex = true
			units[14] = { team = RED, def = TURRET, seenBy = {} }
			gadget:Update()
			gadget:UnitDestroyed(14, TURRET, RED, nil, nil, nil, DEATHS.Reclaimed)
			assert.same({}, getLost())
			gadget:UnitDestroyed(14, TURRET, RED, 21, TANK, BLUE, 1)
			assert.same({ free = { { 11, 20 } } }, getLost())
			gadget:GameFrame(frame + 300)
			start(false)
			assert.same({ free = { { 11, 20 } } }, getLost())
		end)

		it("tells no loss where the team gave a unit up itself", function()
			start(false)
			gadget:Update()
			for _, name in ipairs({ "Reclaimed", "ConstructionDecay", "FactoryCancel", "KilledByLua" }) do
				gadget:UnitDestroyed(12, TANK, RED, nil, nil, nil, DEATHS[name])
			end
			assert.same({}, eventsByClient()[51])
			seats[1].seatID = 3
			gadget:Update()
			frame = frame + 70 * 30
			gadget:UnitDestroyed(12, TANK, RED, 21, TANK, BLUE, DEATHS.Reclaimed)
			gadget:UnitDestroyed(11, BUILDER, RED, nil, nil, nil, DEATHS.SelfD)
			assert.same({ "unit_destroyed", "unit_destroyed" }, eventsByClient()[51])
			assert.same({ 12, 11 }, lostUnitIDs)
		end)

		it("reports a factory with a unit that cannot get out", function()
			start(false)
			units[15] = { team = RED, def = FACTORY, seenBy = {} }
			gadget:Update()
			assert.same({ "factory_blocked" }, eventsByClient()[51])
			for _, delivery in ipairs(delivered) do
				local event = delivery.message.events[1]
				if event then
					assert.equal("armvp", event.name)
					assert.same({ unit_id = 12, name = "armstump" }, event.blocked_by)
				end
			end
		end)

		it("reports a builder that runs out of orders once", function()
			start(false)
			gadget:Update()
			idle[11] = true
			local events = eventsByClient()
			assert.same({ "unit_idle" }, events[51])
			assert.same({}, events[52])
		end)

		describe("with groups", function()
			local function call(method, params)
				requests = { { clientID = 51, teamID = RED, id = 1, method = method, params = params or {} } }
				gadget:Update()
				return table.remove(delivered).message
			end

			before_each(function()
				start(false)
				gadget:Update()
				env.Spring.GetUnitIsBeingBuilt = function()
					return false
				end
				env.Spring.GetUnitHealth = function()
					return 1, 1
				end
				idle[11] = true
				local defend = { x = 10, z = 20, radius = 50 }
				local response = call("set_group", { group = "guard", add = { 11 }, defend = defend })
				assert(response.ok, response.error)
			end)

			it(
				"does not call a unit idle that waits for its group, or that its group has back after an order from a person",
				function()
					assert.equal(0xF00D, registered)
					assert.same({}, call("get_summary").result.idle_builders)
					gadget:UnitCommand(11, BUILDER, RED, 10, {}, {}, 1, -1, true, true)
					gadget:UnitCommand(11, BUILDER, RED, FIRE_STATE, {}, {}, 1, 0, true, false)
					assert.is_nil(call("list_groups").result.groups[1].on_direct_orders)
					gadget:UnitCommand(11, BUILDER, RED, 10, {}, {}, 1, 0, true, false)
					assert.equal(1, call("list_groups").result.groups[1].on_direct_orders)
					assert.same({}, call("get_summary").result.idle_builders)
				end
			)

			it("keeps the groups while LuaUI reloads, but not for a new seat", function()
				local before = seats
				seats = nil
				gadget:Update()
				seats = before
				gadget:Update()
				assert.equal("guard", call("list_groups").result.groups[1].group)
				assert.equal(300, call("set_updates", { interval_seconds = 300 }).result.interval_seconds)
				-- it mostly reloads between two updates, and the clients take a moment
				seats, runID = {}, "second"
				gadget:Update()
				gadget:Update()
				seats = before
				gadget:Update()
				assert.equal("guard", call("list_groups").result.groups[1].group)
				assert.equal(300, call("set_updates").result.interval_seconds)
				seats = { { seatID = 3, teamID = RED, clientID = 51 } }
				gadget:Update()
				assert.same({}, call("list_groups").result.groups)
			end)
		end)

		describe("in a saved game", function()
			local LOOP = "tell(args.word) while true do wait(1) end"

			local function call(method, params)
				requests = { { clientID = 51, teamID = RED, id = 1, method = method, params = params or {} } }
				gadget:Update()
				return table.remove(delivered).message.result
			end

			local function load()
				frame = 900
				start(false)
				-- the clients come a moment later
				local before = seats
				seats = {}
				gadget:Update()
				seats = before
				gadget:Update()
			end

			before_each(function()
				frame = 0
				start(false)
				gadget:Update()
				frame = 300
				assert(call("set_group", { group = "army", add = { 12 } }))
				assert(call("run_script", { group = "army", name = "loop", code = LOOP, args = { word = "hi" } }))
				assert(call("set_updates", { interval_seconds = 300 }))
				assert(call("set_group", { group = "guard", add = { 11 }, defend = { x = 10, z = 20, radius = 50 } }))
			end)

			it("has the groups, standing orders, scripts and settings again, and tells the widget", function()
				assert.is_nil(loadTold)
				load()
				assert.equal(30, loadTold.time)
				assert.same({ [77] = { unitID = 77 } }, importedArmies)
				local groups = call("list_groups").groups
				assert.same({ "army", "guard" }, { groups[1].group, groups[2].group })
				assert.is_true(groups[1].script)
				assert.equal(50, groups[2].standing_orders.defend.radius)
				assert.equal("loop", call("list_scripts").running[1].script)
				assert.equal(300, call("set_updates").interval_seconds)
				gadget:GameFrame(frame)
				for second = 1, 21 do
					gadget:GameFrame(frame + second * 30)
				end
				assert.equal("hi", delivered[1].message.events[1].text)
			end)

			it("can be saved and loaded again", function()
				load()
				load()
				assert.equal(2, #call("list_groups").groups)
				assert.equal(1, #call("list_scripts").running)
			end)

			it("does not start a script that the player turned off since", function()
				load()
				local getScript = env.Script.LuaUI.McpGetScript
				start(false)
				env.Script.LuaUI.McpGetScript = function(name)
					return name == "loop" and { isEnabled = false } or getScript(name)
				end
				gadget:Update()
				assert.same({}, call("list_scripts").running)
				assert.equal(2, #call("list_groups").groups)
			end)

			it("does without what it cannot read", function()
				for name in pairs(rulesParams) do
					rulesParams[name] = "{s5:gro"
				end
				load()
				assert.same({}, call("list_groups").groups)
			end)

			it("keeps nothing of a client that left", function()
				seats = {}
				gadget:Update()
				assert.same({}, rulesParams)
			end)
		end)

		it("starts afresh for a new seat on the same team", function()
			start(false)
			gadget:Update()
			gadget:UnitDamaged(12, TANK, RED)
			seats = { { seatID = 3, teamID = RED, clientID = 53 } }
			gadget:Update()
			assert.same({ [53] = {} }, eventsByClient())
			assert.equal(3, delivered[1].seatID)
		end)

		it("tells the end of the game once to each team, at once", function()
			start(false)
			gadget:Update()
			gadget:TeamDied(RED)
			gadget:GameOver({ BLUE + 10 })
			assert.equal(2, #delivered)
			assert.is_false(delivered[1].message.events[1].won)
			assert.is_true(delivered[2].message.events[1].won)
			assert.equal(BLUE, delivered[2].message.summary.readAs)
		end)
	end)

	describe("in synced code", function()
		local function send(playerID, message)
			gadget:RecvLuaMsg(message, playerID)
			return table.remove(given)
		end

		before_each(function()
			start(true)
		end)

		it("gives an order to the units that the team still has", function()
			assert.same({ { 11, 12 }, 10, { 1, 2, 3 }, { "shift" } }, send(0, "mcp_order|1|10|shift|11,12,21,99|1,2,3"))
			assert.same({ 11, 11, 12, 12 }, madeRoom)
			assert.is_nil(send(0, "mcp_order|1|10|shift|21|1,2,3"))
		end)

		it("toggles the wait only of units that are in the other state", function()
			units[11].order = 5
			units[13] = { team = RED, def = BUILDER, seenBy = {}, factoryQueue = { { id = 5 } } }
			units[14] = { team = RED, def = BUILDER, seenBy = {}, factoryQueue = {} }
			assert.same({ { 12, 14 }, 5, {}, {} }, send(0, "mcp_order|1|5||11,12,13,14|1"))
			assert.same({ { 11, 13 }, 5, {}, {} }, send(0, "mcp_order|1|5||11,12,13,14|0"))
		end)

		it("has units finish their building first when told to, and the others go at once", function()
			units[13] = { team = RED, def = TURRET, seenBy = {} }
			local isBeingBuilt = true
			env.Spring.GetUnitIsBuilding = function(unitID)
				return unitID == 11 and 13 or nil
			end
			env.Spring.GetUnitIsBeingBuilt = function()
				return isBeingBuilt
			end
			env.Spring.GiveOrderToUnit = function(...)
				given[#given + 1] = { ... }
			end
			gadget:RecvLuaMsg("mcp_order|1|10|finish|11,12|1,2,3", 0)
			assert.same({
				{ 11, 40, { 13 }, {} },
				{ 11, 10, { 1, 2, 3 }, { "shift" } },
				{ { 12 }, 10, { 1, 2, 3 }, {} },
			}, given)
			-- queueing the same repair twice would cancel it
			assert.same({ { 11 }, 40, { 13 }, {} }, send(0, "mcp_order|1|40|finish|11|13"))
			isBeingBuilt = false
			assert.same({ { 11 }, 10, { 1, 2, 3 }, {} }, send(0, "mcp_order|1|10|finish|11|1,2,3"))
		end)

		it("sets how many missiles a silo keeps, only for the team's own", function()
			units[13] = { team = RED, def = SILO, seenBy = {} }
			gadget:RecvLuaMsg("mcp_order|1|100||13,21|3", 0)
			assert.same({ { 13, 3 } }, stockpileTargets)
			assert.same({}, given)
		end)

		it("reports the flight of a missile", function()
			units[13] = { team = RED, def = SILO, seenBy = {} }
			gadget:ProjectileCreated(900, 13, NUKE)
			gadget:ProjectileCreated(901, 13, NUKE + 1)
			gadget:ProjectileDestroyed(900, 13, NUKE)
			assert.same({
				{ "mcpMissileLaunched", 900, 13, SILO, RED, 500, 600 },
				{ "mcpMissileEnded", 900, 500, 2000, 400 },
			}, toUnsynced)
		end)

		it("takes orders only from the player who runs the team, in a game without other players", function()
			assert.is_nil(send(0, "mcp_order|3|10||31|1,2,3"))
			players[1] = { spectator = true, team = 0 }
			assert.is_nil(send(1, "mcp_order|1|10||11|1,2,3"))
			assert.is_table(send(0, "mcp_order|1|10||11|1,2,3"))
			players[1].spectator = false
			assert.is_nil(send(0, "mcp_order|1|10||11|1,2,3"))
		end)

		it("leaves the messages of others alone", function()
			assert.is_false(gadget:RecvLuaMsg("something else", 0))
		end)
	end)
end)
