local BuildFunctions = VFS.Include("common/springUtilities/buildFunctions.lua")
local SpecEnv = require("spec/support/spec_env")

local MY_TEAM, ALLY_TEAM, ENEMY_TEAM, GAIA_TEAM = 0, 1, 2, 3
local MAX_UNITS = 32000

local COMMANDER, LAB, SOLAR, TANK, LLT, EXTRACTOR, WIND, SHIELD, NANO, MOHO, GEO = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11

local function makeUnitDef(id, name, fields)
	local unitDef = {
		id = id,
		name = name,
		customParams = {},
		weapons = {},
		buildOptions = {},
		buildSpeed = 0,
		buildDistance = 0,
		speed = 0,
		energyMake = 0,
		energyUpkeep = 0,
		metalMake = 0,
		extractsMetal = 0,
		windGenerator = 0,
		tidalGenerator = 0,
		metalCost = 100,
		energyCost = 1000,
		buildTime = 2000,
		health = 500,
		sightDistance = 400,
		radarDistance = 0,
		maxWeaponRange = 0,
		xsize = 4,
		zsize = 6,
	}
	for key, value in pairs(fields) do
		unitDef[key] = value
	end
	return unitDef
end

local function makeWeaponDef(fields)
	local weaponDef = {
		type = "Cannon",
		customParams = {},
		damages = { [0] = 30, [1] = 10 },
		reload = 0.5,
		salvoSize = 1,
		salvoDelay = 0,
		projectiles = 1,
		interceptor = 0,
	}
	for key, value in pairs(fields) do
		weaponDef[key] = value
	end
	return weaponDef
end

describe("MCP queries", function()
	local units ---@type table<integer, table>
	local features ---@type table<integer, table>
	local teams ---@type table<integer, table>
	local teamRules ---@type table<integer, table>
	local isBlocked ---@type fun(x: number, z: number): boolean
	local spots ---@type { isMetalMap: boolean, metal: table[], geo: table[] }
	local queries ---@type table
	local env ---@type table

	local function addUnit(unitID, unitDefID, teamID, fields)
		local unit = { def = unitDefID, team = teamID, x = 0, z = 0, health = 500, progress = 1, queue = {} }
		for key, value in pairs(fields or {}) do
			unit[key] = value
		end
		units[unitID] = unit
	end

	local function idsOf(rows)
		local ids = {}
		for i, row in ipairs(rows) do
			ids[i] = row.unit_id or row.feature_id
		end
		return ids
	end

	before_each(function()
		units, features, teamRules = {}, {}, {}
		teams = {
			[MY_TEAM] = { leader = 0, side = "Random", ally = 0 },
			[ALLY_TEAM] = { leader = 1, side = "Cortex", ally = 0 },
			[ENEMY_TEAM] = { leader = 0, hasAI = true, side = "Cortex", ally = 1 },
			[GAIA_TEAM] = { leader = -1, side = "", ally = 2 },
		}
		teamRules[MY_TEAM] = { startUnit = COMMANDER }

		local unitDefs = {
			makeUnitDef(COMMANDER, "armcom", {
				speed = 37.5,
				buildSpeed = 300,
				buildDistance = 145,
				buildOptions = { SOLAR, EXTRACTOR, LAB },
				weapons = { { weaponDef = 0, onlyTargets = { notsub = true } }, { weaponDef = 2, onlyTargets = {} } },
			}),
			makeUnitDef(LAB, "armlab", { isFactory = true, buildSpeed = 150, buildOptions = { TANK } }),
			makeUnitDef(SOLAR, "armsolar", { energyUpkeep = -20, customParams = { unitgroup = "energy" } }),
			makeUnitDef(TANK, "armstump", {
				speed = 80,
				weapons = { { weaponDef = 0, onlyTargets = { surface = true } } },
				customParams = { techlevel = "2" },
			}),
			makeUnitDef(LLT, "armllt", { weapons = { { weaponDef = 0, onlyTargets = { surface = true } } } }),
			makeUnitDef(EXTRACTOR, "armmex", { extractsMetal = 0.001, customParams = { unitgroup = "metal" } }),
			makeUnitDef(WIND, "armwin", { windGenerator = 25, customParams = { unitgroup = "energy" } }),
			makeUnitDef(SHIELD, "armgate", { weapons = { { weaponDef = 1, onlyTargets = {} } } }),
			makeUnitDef(NANO, "armnanotc", { buildSpeed = 200, canAssist = true }),
			makeUnitDef(MOHO, "armmoho", { extractsMetal = 0.004, customParams = { techlevel = "2" } }),
			makeUnitDef(GEO, "armgeo", { customParams = { geothermal = 1 } }),
		}
		local unitDefNames = {}
		for _, unitDef in ipairs(unitDefs) do
			unitDefNames[unitDef.name] = unitDef
		end

		local CMD =
			{ STOP = 0, WAIT = 5, MOVE = 10, PATROL = 15, FIGHT = 16, ATTACK = 20, AREA_ATTACK = 21, GUARD = 25 }
		CMD.REPAIR, CMD.SELFD, CMD.LOAD_UNITS, CMD.LOAD_ONTO, CMD.UNLOAD_UNITS = 40, 65, 75, 76, 80
		CMD.UNLOAD_UNIT, CMD.RECLAIM, CMD.MANUALFIRE, CMD.RESURRECT, CMD.CAPTURE = 81, 90, 105, 125, 130
		CMD.OPT_INTERNAL = 8

		-- The engine answers nil for a unit outside the player's sight and radar.
		local function visible(unitID)
			local unit = units[unitID]
			return unit and not unit.hidden and unit or nil
		end
		local function readable(unitID)
			local unit = visible(unitID)
			return unit and teams[unit.team].ally == 0 and unit or nil
		end
		local function visibleIDs(teamID)
			local ids = {}
			for unitID in pairs(units) do
				if visible(unitID) and (not teamID or units[unitID].team == teamID) then
					ids[#ids + 1] = unitID
				end
			end
			return ids
		end

		spots = {
			isMetalMap = false,
			metal = { { x = 100, z = 100, worth = 2000 }, { x = 500, z = 100, worth = 1000 } },
			geo = {},
		}

		env = SpecEnv.new({
			Script = {
				LuaUI = {
					McpGetUnitText = function(unitDefID)
						return unitDefs[unitDefID].name .. " title", "A description"
					end,
					McpGetSpots = function()
						return spots
					end,
					McpGetSpotPositions = function(isMetal, index)
						local spot = spots[isMetal and "metal" or "geo"][index]
						return { { x = spot.x + 72, z = spot.z }, { x = spot.x + 8, z = spot.z } }
					end,
				},
			},
			-- The engine adds bit_and; every order in these specs has no options.
			math = {
				bit_and = function()
					return 0
				end,
			},
			CMD = CMD,
			GameCMD = {
				RAW_MOVE = 39812,
				AREA_ATTACK_GROUND = 39954,
				TRANSPORT_AREA_LOAD = 39751,
				TRANSPORT_LOAD_UNIT = 39752,
			},
			UnitDefs = unitDefs,
			UnitDefNames = unitDefNames,
			WeaponDefs = {
				[0] = makeWeaponDef({}),
				[1] = makeWeaponDef({ type = "Shield" }),
				[2] = makeWeaponDef({ type = "DGun", manualFire = true }),
			},
			FeatureDefs = { { name = "armstump_dead" } },
			BAR = {
				Lava = { isLavaMap = false },
				Utilities = { GetFootprintSize = BuildFunctions.GetFootprintSize },
			},
			gl = {
				GetMapRendering = function()
					return false
				end,
			},
			Game = {
				mapName = "Test Map",
				mapSizeX = 2048,
				mapSizeZ = 1024,
				squareSize = 8,
				footprintScale = 2,
				maxUnits = MAX_UNITS,
				extractorRadius = 90,
				windMin = 0,
				windMax = 20,
				tidal = 15,
				armorTypes = { default = 0, vtol = 1 },
			},
			Spring = {
				GetGaiaTeamID = function()
					return GAIA_TEAM
				end,
				GetTeamList = function()
					return { MY_TEAM, ALLY_TEAM, ENEMY_TEAM, GAIA_TEAM }
				end,
				AreTeamsAllied = function(a, b)
					return teams[a].ally == teams[b].ally
				end,
				GetTeamInfo = function(teamID)
					local team = teams[teamID]
					return teamID, team.leader, team.dead or false, team.hasAI or false, team.side, team.ally
				end,
				GetTeamLuaAI = function()
					return ""
				end,
				GetAIInfo = function()
					return 0, 0, 0, "BARb"
				end,
				GetPlayerInfo = function(playerID)
					return "player" .. playerID
				end,
				GetGameRulesParam = function() end,
				GetTeamRulesParam = function(teamID, key)
					local value = (teamRules[teamID] or {})[key]
					if value ~= nil then -- the engine returns nothing, not nil, for a param it hides
						return value
					end
				end,
				GetUnitRulesParam = function(unitID, name)
					return units[unitID].rules and units[unitID].rules[name]
				end,
				GetTeamRulesParams = function(teamID)
					return teamRules[teamID]
				end,
				GetSideData = function()
					return {
						{ sideName = "armada", startUnit = "armcom" },
						{ sideName = "cortex", startUnit = "corcom" },
					}
				end,
				GetTeamResources = function(_, resource)
					return resource == "metal" and 250.126 or 900, 1000, 12, 8, 10
				end,
				GetTeamStartPosition = function()
					return 0, 0, 0
				end,
				GetGameSpeed = function()
					return 2, 1.5, false
				end,
				GetWind = function()
					return 0, 0, 0, 7.256
				end,
				IsGameOver = function()
					return false
				end,
				GetGroundExtremes = function()
					return -200, 300, -50, 250
				end,
				GetGroundHeight = function()
					return 0
				end,
				GetModOptions = function()
					return {}
				end,
				ValidUnitID = function(unitID)
					return visible(unitID) ~= nil
				end,
				GetTeamUnits = visibleIDs,
				GetAllUnits = function()
					return visibleIDs()
				end,
				GetUnitsInCylinder = function(x, z, radius)
					local ids = {}
					for _, unitID in ipairs(visibleIDs()) do
						local unit = units[unitID]
						if math.abs(unit.x - x) <= radius and math.abs(unit.z - z) <= radius then
							ids[#ids + 1] = unitID
						end
					end
					return ids
				end,
				GetUnitTeam = function(unitID)
					local unit = visible(unitID)
					return unit and unit.team
				end,
				GetUnitDefID = function(unitID)
					local unit = visible(unitID)
					return unit and not unit.radar and unit.def or nil
				end,
				GetUnitPosition = function(unitID)
					local unit = visible(unitID)
					if unit then
						return unit.x, 0, unit.z
					end
				end,
				GetUnitHealth = function(unitID)
					local unit = visible(unitID)
					if unit and not unit.radar then
						return unit.health, 500, 0, 0, unit.progress
					end
				end,
				GetUnitIsBeingBuilt = function(unitID)
					local unit = visible(unitID)
					return unit ~= nil and unit.progress < 1
				end,
				GetUnitStates = function(unitID, asTable)
					if not readable(unitID) then
						return nil
					elseif asTable == false then
						return 2
					end
					return { firestate = 2, movestate = 1, ["repeat"] = true }
				end,
				GetUnitCommandCount = function(unitID)
					local unit = readable(unitID)
					return unit and #unit.queue
				end,
				GetFactoryCommandCount = function(unitID)
					local unit = readable(unitID)
					return unit and #unit.queue
				end,
				GetUnitCurrentCommand = function(unitID, index)
					local unit = readable(unitID)
					local command = unit and unit.queue[index or 1]
					if command then
						return command.id, 0, 0, unpack(command.params)
					end
				end,
				GetUnitCommands = function(unitID)
					local unit = readable(unitID)
					return unit and unit.queue
				end,
				GetFactoryCommands = function(unitID)
					local unit = readable(unitID)
					return unit and unit.queue
				end,
				GetAllFeatures = function()
					local ids = {}
					for featureID in pairs(features) do
						ids[#ids + 1] = featureID
					end
					return ids
				end,
				GetFeatureDefID = function()
					return 1
				end,
				GetFeaturePosition = function(featureID)
					return features[featureID].x, 0, features[featureID].z
				end,
				GetFeatureResources = function(featureID)
					return features[featureID].metal, 500, features[featureID].energy, 500
				end,
				GetFeatureResurrect = function(featureID)
					return features[featureID].unit or ""
				end,
				Pos2BuildPos = function(_, x, y, z)
					return math.floor(x / 16 + 0.5) * 16, y, math.floor(z / 16 + 0.5) * 16
				end,
				TestBuildOrder = function(_, x, _, z)
					return isBlocked(x, z) and 0 or 2
				end,
			},
		})
		isBlocked = function()
			return false
		end
		queries = SpecEnv.include(env, "modules/mcp_bridge/queries.lua")
	end)

	describe("get_summary", function()
		it("counts finished units by name and the others as under construction", function()
			addUnit(1, COMMANDER, MY_TEAM)
			addUnit(2, SOLAR, MY_TEAM)
			addUnit(3, SOLAR, MY_TEAM)
			addUnit(4, SOLAR, MY_TEAM, { progress = 0.5 })
			addUnit(5, SOLAR, ALLY_TEAM)

			local summary = queries.get_summary(MY_TEAM, {})

			assert.are.same({ armcom = 1, armsolar = 2 }, summary.own_units)
			assert.are.equal(1, summary.under_construction)
		end)

		it("lists finished mobile builders and factories without orders as idle", function()
			addUnit(1, COMMANDER, MY_TEAM)
			addUnit(2, COMMANDER, MY_TEAM, { queue = { { id = 10, params = { 1, 0, 1 } } } })
			addUnit(3, COMMANDER, MY_TEAM, { progress = 0.5 })
			addUnit(4, LAB, MY_TEAM)
			addUnit(5, LAB, MY_TEAM, { queue = { { id = -TANK, params = {} } } })
			addUnit(6, TANK, MY_TEAM)
			addUnit(7, NANO, MY_TEAM)

			local summary = queries.get_summary(MY_TEAM, {})

			assert.are.same({ 1 }, summary.idle_builders)
			assert.are.same({ 4 }, summary.idle_factories)
		end)

		it("lists factories that a wait order holds as paused, and not as idle", function()
			addUnit(1, LAB, MY_TEAM, { queue = { { id = env.CMD.WAIT, params = {} }, { id = -TANK, params = {} } } })
			addUnit(2, LAB, MY_TEAM, { queue = { { id = env.CMD.WAIT, params = {} } } })
			addUnit(3, LAB, MY_TEAM, { queue = { { id = -TANK, params = {} } } })

			local summary = queries.get_summary(MY_TEAM, {})

			assert.are.same({ 1, 2 }, summary.paused_factories)
			assert.are.same({}, summary.idle_factories)
		end)

		it("counts visible enemies, and radar contacts as unknown", function()
			addUnit(1, TANK, ENEMY_TEAM)
			addUnit(2, TANK, ENEMY_TEAM, { radar = true })
			addUnit(3, TANK, ENEMY_TEAM, { hidden = true })
			addUnit(4, TANK, GAIA_TEAM)

			assert.are.same({ armstump = 1, unknown = 1 }, queries.get_summary(MY_TEAM, {}).visible_enemies)
		end)

		it("reads the economy and the clock before the game has started", function()
			local summary = queries.get_summary(MY_TEAM, {})

			assert.is_false(summary.started)
			assert.are.equal(0, summary.time)
			assert.are.equal(2, summary.speed)
			assert.are.equal("armada", summary.faction)
			assert.is_near(250.13, summary.metal.current, 1e-3)
			assert.are.equal(8, summary.metal.income)
			assert.are.equal(12, summary.metal.pull)
			assert.is_near(7.26, summary.wind, 1e-3)
		end)
	end)

	describe("get_map", function()
		it("says who holds each spot", function()
			addUnit(1, EXTRACTOR, MY_TEAM, { x = 108, z = 100 })
			addUnit(2, EXTRACTOR, ENEMY_TEAM, { x = 508, z = 100 })
			addUnit(3, TANK, MY_TEAM, { x = 900, z = 100 })
			spots.metal[3] = { x = 900, z = 100, worth = 1000 }

			local map = queries.get_map(MY_TEAM, {})

			assert.are.same(
				{ own = { { 100, 100 } }, enemy = { { 500, 100 } }, free = { { 900, 100 } } },
				map.metal_spots
			)
			assert.is_true(map.water)
			assert.is_nil(map.metal_map)
		end)

		it("counts a spot as the enemy's while the team remembers an extractor there", function()
			addUnit(2, EXTRACTOR, ENEMY_TEAM, { x = 508, z = 100 })
			SpecEnv.include(env, "modules/mcp_bridge/enemy_memory.lua").See(MY_TEAM, 2)
			units[2].hidden = true
			assert.are.same({ { 500, 100 } }, queries.get_map(MY_TEAM, {}).metal_spots.enemy)
		end)

		it("leaves out the start position until there is one", function()
			assert.is_nil(queries.get_map(MY_TEAM, {}).start_position)

			env.Spring.GetTeamStartPosition = function()
				return 300, 10, 400
			end
			assert.are.same({ x = 300, z = 400 }, queries.get_map(MY_TEAM, {}).start_position)
		end)

		it("marks a metal map, which has no spots", function()
			spots.isMetalMap, spots.metal = true, {}

			local map = queries.get_map(MY_TEAM, {})

			assert.is_true(map.metal_map)
			assert.are.same({}, map.metal_spots)
		end)
	end)

	it("list_teams leaves out Gaia and does not reveal an enemy's faction beyond its lobby choice", function()
		teams[ENEMY_TEAM].side = "Random"

		local rows = queries.list_teams(MY_TEAM, {}).teams

		assert.are.equal(3, #rows)
		assert.are.same({ "self", "ally", "enemy" }, { rows[1].relation, rows[2].relation, rows[3].relation })
		assert.are.same({ "armada", "cortex", "random" }, { rows[1].faction, rows[2].faction, rows[3].faction })
		assert.are.same({ "player0", "player1", "BARb" }, { rows[1].name, rows[2].name, rows[3].name })
		assert.is_true(rows[3].is_ai)
	end)

	describe("list_units", function()
		it("gathers own units into areas by default, with IDs for those that take orders", function()
			addUnit(1, COMMANDER, MY_TEAM, { x = 100, health = 250 })
			addUnit(2, TANK, MY_TEAM, { x = 200, queue = { { id = 10, params = { 1, 0, 1 } } } })
			addUnit(3, SOLAR, MY_TEAM, { x = 300 })
			addUnit(4, SOLAR, MY_TEAM, { x = 400, progress = 0.5 })
			addUnit(5, LLT, MY_TEAM, { x = 1500 })

			local result = queries.list_units(MY_TEAM, {})

			assert.are.same({
				{
					x = 250,
					z = 0,
					units = { armcom = { 1 }, armstump = { 2 }, armsolar = 2 },
					unfinished = { armsolar = 1 },
					orders = { move = 1, none = 1 },
					health = 0.83,
				},
				{ x = 1500, z = 0, units = { armllt = 1 } },
			}, result.areas)
			assert.are.equal(5, result.total)
			assert.is_nil(result.truncated)
		end)

		it("gives the nearest areas first around a point, and says when there are more than the limit", function()
			addUnit(1, LLT, MY_TEAM, { x = 1500 })
			addUnit(2, LLT, MY_TEAM, { x = 1600 })
			addUnit(3, LLT, MY_TEAM, { x = 0 })

			local result = queries.list_units(MY_TEAM, { x = 0, z = 0, radius = 2000, limit = 1 })

			assert.are.same({ { x = 0, z = 0, units = { armllt = 1 } } }, result.areas)
			assert.are.equal(3, result.total)
			assert.is_true(result.truncated)
		end)

		it("counts enemies, and gives their IDs when asked", function()
			addUnit(1, TANK, ENEMY_TEAM)
			addUnit(2, TANK, ENEMY_TEAM)
			addUnit(3, TANK, ENEMY_TEAM, { radar = true })

			local counted = queries.list_units(MY_TEAM, { scope = "enemy" })
			local named = queries.list_units(MY_TEAM, { scope = "enemy", detail = "ids" })

			assert.are.same({ { x = 0, z = 0, units = { armstump = 2, unknown = 1 } } }, counted.areas)
			assert.are.same({ armstump = { 1, 2 }, unknown = { 3 } }, named.areas[1].units)
		end)

		it("returns a row for each of the player's own units when asked, with its current order", function()
			addUnit(
				1,
				COMMANDER,
				MY_TEAM,
				{ x = 10.126, health = 250, queue = { { id = -SOLAR, params = { 1, 0, 1, 0 } } } }
			)
			addUnit(2, LAB, MY_TEAM, { progress = 0.25, queue = { { id = -TANK, params = {} } } })
			addUnit(3, TANK, ALLY_TEAM)

			local result = queries.list_units(MY_TEAM, { detail = "units" })

			assert.are.same({ 1, 2 }, idsOf(result.units))
			assert.are.equal(10, result.units[1].x)
			assert.is_near(0.5, result.units[1].health, 1e-3)
			assert.are.equal("build", result.units[1].order)
			assert.is_nil(result.units[1].build_progress)
			assert.is_nil(result.units[2].team_id)
			assert.are.equal("produce", result.units[2].order)
			assert.is_near(0.25, result.units[2].build_progress, 1e-3)
		end)

		it("shows a radar contact without its type or health", function()
			addUnit(1, TANK, ENEMY_TEAM, { radar = true, x = 5, z = 6 })
			addUnit(2, TANK, ENEMY_TEAM, { hidden = true })

			local result = queries.list_units(MY_TEAM, { scope = "enemy", detail = "units" })

			assert.are.same({ { unit_id = 1, team_id = ENEMY_TEAM, x = 5, z = 6, radar = true } }, result.units)
		end)

		it("lists enemy buildings that were seen earlier, and filters them like the others", function()
			env.GG.mcpEnemyMemory[MY_TEAM] = {
				[7] = { unitID = 7, defID = LLT, x = 300, y = 0, z = 0, frame = 900 },
				[8] = { unitID = 8, defID = SOLAR, x = 900, y = 0, z = 0, frame = 960 },
			}
			addUnit(7, LLT, ENEMY_TEAM, { hidden = true, x = 300 })
			addUnit(1, TANK, ENEMY_TEAM, { x = 200 })

			local near = queries.list_units(MY_TEAM, { scope = "enemy", x = 0, z = 0, radius = 500, detail = "units" })
			assert.are.same({ 1, 7 }, idsOf(near.units))
			assert.are.same({ unit_id = 7, name = "armllt", x = 300, z = 0, last_seen = 30 }, near.units[2])
			local economy = queries.list_units(MY_TEAM, { scope = "enemy", kind = "economy", detail = "units" })
			assert.are.same({ 8 }, idsOf(economy.units))
			assert.are.same({}, queries.list_units(MY_TEAM, {}).areas)
			assert.are.same({ armllt = 1, armsolar = 1 }, queries.get_summary(MY_TEAM).remembered_enemies)
		end)

		it("keeps the enemy buildings seen earlier apart, with the places of the armed ones", function()
			env.UnitDefs[LLT].maxWeaponRange = 430
			env.GG.mcpEnemyMemory[MY_TEAM] = {
				[7] = { unitID = 7, defID = LLT, x = 300, y = 0, z = 0, frame = 900 },
				[8] = { unitID = 8, defID = SOLAR, x = 400, y = 0, z = 0, frame = 960 },
			}
			addUnit(1, TANK, ENEMY_TEAM, { x = 200 })

			local result = queries.list_units(MY_TEAM, { scope = "enemy" })

			assert.are.same({
				{ x = 300, z = 0, units = { armstump = 1 }, remembered = { armllt = 1, armsolar = 1 } },
			}, result.areas)
			assert.are.same({ armllt = { max_range = 430, places = { { 300, 0, 30 } } } }, result.remembered_armed)
		end)

		it("sorts by distance inside an area and reports what the limit cut off", function()
			addUnit(1, TANK, MY_TEAM, { x = 90 })
			addUnit(2, TANK, MY_TEAM, { x = 10 })
			addUnit(3, TANK, MY_TEAM, { x = 50 })
			addUnit(4, TANK, MY_TEAM, { x = 101 })

			local result = queries.list_units(MY_TEAM, { x = 0, z = 0, radius = 100, limit = 2, detail = "units" })

			assert.are.same({ 2, 3 }, idsOf(result.units))
			assert.are.equal(3, result.total)
			assert.is_true(result.truncated)
		end)

		it("filters by kind and name", function()
			for unitDefID = 1, 9 do
				addUnit(unitDefID, unitDefID, MY_TEAM)
			end
			local expected = {
				builder = { COMMANDER, NANO },
				factory = { LAB },
				economy = { SOLAR, EXTRACTOR, WIND },
				combat = { TANK, LLT },
				building = { SHIELD },
			}
			for kind, unitIDs in pairs(expected) do
				assert.are.same(unitIDs, idsOf(queries.list_units(MY_TEAM, { kind = kind, detail = "units" }).units))
			end
			assert.are.same({ LLT }, idsOf(queries.list_units(MY_TEAM, { name = "armllt", detail = "units" }).units))
		end)

		it("explains params it cannot use", function()
			for _, params in ipairs({
				{ scope = "everyone" },
				{ kind = "tank" },
				{ detail = "everything" },
				{ name = "nosuchunit" },
				{ x = 1, z = 1 },
				{ limit = 0 },
				{ limit = "many" },
			}) do
				local result, err = queries.list_units(MY_TEAM, params)
				assert.is_nil(result)
				assert.is_string(err)
			end
		end)
	end)

	describe("get_unit", function()
		it("describes orders with their target or position", function()
			addUnit(1, COMMANDER, MY_TEAM, {
				queue = {
					{ id = -SOLAR, params = { 64, 0, 80, 2 } },
					{ id = 90, params = { MAX_UNITS + 7 } },
					{ id = 40, params = { 12, 5, 0, 5, 100 } },
					{ id = 90, params = { 10, 0, 20, 300 } },
				},
			})

			local unit = queries.get_unit(MY_TEAM, { unit_id = 1 })

			assert.are.same({
				{ command = "build", name = "armsolar", x = 64, z = 80, facing = 2 },
				{ command = "reclaim", feature_id = 7 },
				{ command = "repair", target_id = 12 },
				{ command = "reclaim", x = 10, z = 20, radius = 300 },
			}, unit.orders)
			assert.are.equal("fire_at_will", unit.fire_state)
			assert.are.equal("maneuver", unit.move_state)
			assert.is_true(unit["repeat"])
		end)

		it("groups a factory's queue by unit", function()
			local queue = {}
			for i, unitDefID in ipairs({ TANK, TANK, COMMANDER, TANK }) do
				queue[i] = { id = -unitDefID, params = {} }
			end
			queue[5] = { id = 0, params = {} } -- the engine's trace of a unit taken off the queue
			addUnit(1, LAB, MY_TEAM, { queue = queue })

			assert.are.same({
				{ command = "produce", name = "armstump", count = 2 },
				{ command = "produce", name = "armcom", count = 1 },
				{ command = "produce", name = "armstump", count = 1 },
			}, queries.get_unit(MY_TEAM, { unit_id = 1 }).orders)
		end)

		it("keeps an enemy's orders, states and build options out", function()
			addUnit(1, COMMANDER, ENEMY_TEAM)

			local unit = queries.get_unit(MY_TEAM, { unit_id = 1 })

			assert.are.equal("armcom title", unit.title)
			assert.are.equal(500, unit.max_health)
			assert.is_nil(unit.orders)
			assert.is_nil(unit.fire_state)
			assert.is_nil(unit.build_options)
		end)

		it("does not tell a hidden unit from one that does not exist", function()
			addUnit(1, TANK, ENEMY_TEAM, { hidden = true })

			for _, unitID in ipairs({ 1, 2 }) do
				local unit, err = queries.get_unit(MY_TEAM, { unit_id = unitID })
				assert.is_nil(unit)
				assert.are.equal(("Unit %d is not visible or does not exist"):format(unitID), err)
			end
		end)
	end)

	describe("get_unit_type", function()
		it("sums weapon damage and tells anti-air from ground weapons", function()
			local commander = queries.get_unit_type(MY_TEAM, { name = "armcom" })
			local tank = queries.get_unit_type(MY_TEAM, { name = "armstump" })

			assert.is_near(60, tank.dps, 1e-3)
			assert.is_near(60, commander.dps, 1e-3) -- without its D-gun
			assert.is_false(tank.targets_air)
			assert.is_true(commander.targets_air)
			assert.are.equal(2, tank.tech_level)
			assert.are.same({ x = 32, z = 48 }, tank.footprint)
			assert.are.same({ "armsolar", "armmex", "armlab" }, commander.build_options)
		end)

		it("reads income that depends on upkeep, wind or the map's spots", function()
			assert.are.equal(20, queries.get_unit_type(MY_TEAM, { name = "armsolar" }).energy_make)
			assert.is_near(14.9, queries.get_unit_type(MY_TEAM, { name = "armwin" }).energy_make, 1e-3)
			assert.is_near(1.5, queries.get_unit_type(MY_TEAM, { name = "armmex" }).metal_make, 1e-3)
		end)
	end)

	describe("list_build_options", function()
		it("leaves out what is blocked for the team or for this builder", function()
			teamRules[MY_TEAM]["unitdef_blocked_" .. LAB] = "terrain"
			teamRules[MY_TEAM]["builder_blocked_" .. COMMANDER .. "_" .. SOLAR] = "tech"
			addUnit(1, COMMANDER, MY_TEAM)

			local options = queries.list_build_options(MY_TEAM, { unit_id = 1 }).options

			assert.are.equal(1, #options)
			assert.are.equal("armmex", options[1].name)
			assert.are.equal("economy", options[1].kind)
			assert.are.same({ "armmex" }, queries.get_unit(MY_TEAM, { unit_id = 1 }).build_options)
		end)

		it("refuses units that build nothing or belong to someone else", function()
			addUnit(1, TANK, MY_TEAM)
			addUnit(2, COMMANDER, ALLY_TEAM)
			addUnit(3, COMMANDER, ENEMY_TEAM, { radar = true })

			for unitID = 1, 3 do
				local result, err = queries.list_build_options(MY_TEAM, { unit_id = unitID })
				assert.is_nil(result)
				assert.is_string(err)
			end
		end)
	end)

	describe("find_build_position", function()
		it("returns the nearest legal position", function()
			isBlocked = function(x)
				return x < 240
			end

			local position = queries.find_build_position(MY_TEAM, { name = "armsolar", x = 160, z = 160, facing = 1 })

			assert.are.same({ x = 240, z = 160, facing = 1 }, position)
		end)

		it("stays inside the radius and the map", function()
			isBlocked = function(x)
				return x < 240
			end

			local position, err =
				queries.find_build_position(MY_TEAM, { name = "armsolar", x = 160, z = 160, radius = 64 })

			assert.is_nil(position)
			assert.is_string(err)
		end)

		it("puts an extractor on the nearest free spot", function()
			addUnit(1, EXTRACTOR, MY_TEAM, { x = 108, z = 100 })

			local position = queries.find_build_position(MY_TEAM, { name = "armmex", x = 100, z = 100 })

			assert.are.same({ x = 508, z = 100, facing = 0 }, position)
			assert.is_nil(queries.find_build_position(MY_TEAM, { name = "armmex", x = 100, z = 100, radius = 300 }))
		end)

		it("puts a better extractor in the place of the team's old one, but not of an enemy's", function()
			local request = { name = "armmoho", x = 100, z = 100, radius = 300 }
			addUnit(1, EXTRACTOR, MY_TEAM, { x = 116, z = 100 })
			assert.are.same({ x = 116, z = 100, facing = 0 }, queries.find_build_position(MY_TEAM, request))

			units[1].team = ENEMY_TEAM
			assert.is_nil(queries.find_build_position(MY_TEAM, request))
		end)

		it("avoids buildings that a builder has queued", function()
			addUnit(1, COMMANDER, MY_TEAM, {
				queue = {
					{ id = -SOLAR, params = { 160, 0, 160, 0 } },
					{ id = -EXTRACTOR, params = { 100, 0, 100, 0 } },
				},
			})

			local solar = queries.find_build_position(MY_TEAM, { name = "armsolar", x = 160, z = 160 })
			local extractor = queries.find_build_position(MY_TEAM, { name = "armmex", x = 100, z = 100 })

			assert.is_true(math.abs(solar.x - 160) >= 32 or math.abs(solar.z - 160) >= 48)
			assert.are.equal(508, extractor.x)
		end)

		it("puts an extractor anywhere on a metal map", function()
			spots.isMetalMap, spots.metal = true, {}

			local position = queries.find_build_position(MY_TEAM, { name = "armmex", x = 160, z = 160 })

			assert.are.same({ x = 160, z = 160, facing = 0 }, position)
		end)

		it("says why there is no place", function()
			local function why(name, x, radius)
				local _, err = queries.find_build_position(MY_TEAM, { name = name, x = x, z = 100, radius = radius })
				return err
			end
			assert.matches("there is no metal spot that near; the nearest is at 500, 100", why("armmex", 900, 50))
			assert.matches("no geothermal", why("armgeo", 900, 50))

			addUnit(1, COMMANDER, MY_TEAM, { x = 900, queue = { { id = -EXTRACTOR, params = { 100, 0, 100, 0 } } } })
			addUnit(2, EXTRACTOR, ENEMY_TEAM, { x = 508, z = 100 })
			assert.matches("metal spot 100, 100: armcom 1 has it queued", why("armmex", 100, 450))
			assert.matches("; metal spot 500, 100: an enemy's armmex 2 stands there", why("armmex", 100, 450))

			units[1].queue = { { id = -SOLAR, params = { 100, 0, 100, 0 } } }
			assert.matches("queued, such as the armsolar of armcom 1", why("armsolar", 100, 16))
			isBlocked = function()
				return true
			end
			assert.matches("too steep, or units", why("armsolar", 900, 0))
			env.UnitDefs[SOLAR].minWaterDepth = 10
			assert.matches("needs deeper water", why("armsolar", 900, 0))
		end)

		it("refuses mobile units", function()
			assert.is_nil(queries.find_build_position(MY_TEAM, { name = "armstump", x = 160, z = 160 }))
		end)
	end)

	it("list_features gathers wrecks into areas that an order can take in", function()
		features[1] = { x = 90, z = 0, metal = 120, energy = 0, unit = "armstump" }
		features[2] = { x = 10, z = 0, metal = 0, energy = 250 }
		features[3] = { x = 1000, z = 0, metal = 5, energy = 0 }

		local result = queries.list_features(MY_TEAM, {})

		assert.are.same({
			{ x = 50, z = 0, radius = 41, count = 2, metal = 120, energy = 250, wrecks = { armstump = 1 } },
			{ x = 1000, z = 0, radius = 1, count = 1, metal = 5, energy = 0 },
		}, result.areas)
		assert.are.equal(3, result.total)
	end)

	it("list_features returns each one that can be reclaimed or resurrected when asked", function()
		features[1] = { x = 90, z = 0, metal = 120, energy = 0, unit = "armstump" }
		features[2] = { x = 10, z = 0, metal = 0, energy = 250 }
		features[3] = { x = 20, z = 0, metal = 0, energy = 0 }
		local result = queries.list_features(MY_TEAM, { x = 0, z = 0, radius = 100, detail = "features" })

		assert.are.same({
			{ feature_id = 2, name = "armstump_dead", x = 10, z = 0, metal = 0, energy = 250 },
			{
				feature_id = 1,
				name = "armstump_dead",
				x = 90,
				z = 0,
				metal = 120,
				energy = 0,
				resurrectable = "armstump",
			},
		}, result.features)
		assert.are.equal(2, result.total)
	end)
end)
