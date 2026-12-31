local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local TEAM = 0
local COMMANDER, LAB, BOT, SHIP, PLANE, EXTRACTOR, YARD = 1, 2, 3, 4, 5, 6, 7

describe("MCP reach", function()
	local reach, units, frame, searches, env, height

	-- East of 1000 is an island: only the commander walks there, and bots end at the shore. Ships do not start on land.
	before_each(function()
		units, frame, searches = { [1] = { def = COMMANDER, x = 100 } }, 0, 0
		height = 0
		local function builder(name, moveName, buildOptions)
			return {
				name = name,
				speed = 40,
				buildDistance = 130,
				moveDef = { name = moveName },
				buildOptions = buildOptions,
			}
		end
		env = SpecEnv.new({
			GG = {},
			Game = { gameSpeed = 30 },
			UnitDefs = {
				[COMMANDER] = builder("armcom", "commander", { EXTRACTOR, LAB, YARD }),
				[LAB] = { name = "armlab", isFactory = true, speed = 0, buildOptions = { BOT, PLANE } },
				[BOT] = builder("armck", "bot", { EXTRACTOR }),
				[SHIP] = builder("armcs", "boat", { EXTRACTOR }),
				[PLANE] = {
					name = "armca",
					canFly = true,
					speed = 200,
					buildDistance = 130,
					buildOptions = { EXTRACTOR },
				},
				[EXTRACTOR] = { name = "armmex", isMex = true, speed = 0, buildOptions = {} },
				[YARD] = { name = "armsy", isFactory = true, speed = 0, buildOptions = { SHIP } },
			},
			includes = {
				["modules/mcp_bridge/game_facts.lua"] = {
					IsExtractor = function(unitDef)
						return unitDef.isMex == true
					end,
				},
				["common/unitBlocking.lua"] = {
					getBlockedUnitDefs = function()
						return {}
					end,
				},
			},
			Spring = {
				GetGameFrame = function()
					return frame
				end,
				GetGroundHeight = function()
					return height
				end,
				GetTeamUnits = function()
					return table.sortedKeys(units)
				end,
				GetUnitDefID = function(unitID)
					return units[unitID].def
				end,
				GetUnitPosition = function(unitID)
					return units[unitID].x, 0, 100
				end,
				RequestPath = function(moveName, fromX, _, _, x, y, z)
					searches = searches + 1
					if moveName == "boat" then
						return nil
					end
					local isCutOff = moveName == "bot" and (fromX > 1000) ~= (x > 1000)
					return {
						GetPathWayPoints = function()
							return { { isCutOff and 1000 or x + 50, y, z } }
						end,
					}
				end,
			},
		})
		reach = SpecEnv.include(env, "modules/mcp_bridge/reach.lua")
	end)

	it("tells builders that get there from those that do not, and remembers it for a while", function()
		units[2] = { def = BOT, x = 200 }
		units[3] = { def = PLANE, x = 200 }
		local able, unable = reach.Split({ 1, 2, 3 }, 2000, 100)
		assert.same({ 1, 3 }, able)
		assert.same({ 2 }, unable)
		reach.Split({ 1, 2, 3 }, 2000, 100)
		assert.equal(2, searches)

		units[2].x, frame = 1900, 900
		assert.is_true(reach.CanBuildAt(2, 2000, 100))
	end)

	it("picks the place with the shortest way, and measures no more ways than it must", function()
		local detour = 0
		env.Spring.RequestPath = function(_, fromX, _, _, x, y, z)
			searches = searches + 1
			return {
				GetPathWayPoints = function()
					return x == 400 and fromX < 400 and { { 100, y, 100 + detour }, { x, y, z } } or { { x, y, z } }
				end,
			}
		end
		local places = { { x = 5000, z = 100 }, { x = 700, z = 100 }, { x = 400, z = 100 } }
		assert.equal(400, reach.GetNearestPlace(1, places).x)
		assert.equal(1, searches)
		units[1].x, detour = 250, 1000
		assert.equal(700, reach.GetNearestPlace(1, places).x)
		assert.equal(3, searches)

		units[1].x, units[2] = 100, { def = BOT, x = 900 }
		assert.equal(2, reach.GetNearestUnit({ 1, 2 }, 400, 100))
		assert.near(1000 + math.sqrt(300 ^ 2 + 1000 ^ 2), reach.GetLengthFrom(1, 100, 100, 400, 100), 1)
		assert.equal(100, reach.GetLengthFrom(1, 300, 100, 400, 100))
	end)

	it("lists the spots that builders miss, also those from a factory the team could build", function()
		local spots = { { 300, 100 }, { 600, 100 }, { 2000, 100 } }
		assert.same({
			{ builders = { "armck" }, cannot_reach = { { 2000, 100 } } },
			{ builders = { "armcs" }, unknown = true },
		}, reach.Describe(TEAM, spots))
	end)

	it("cannot tell of builders to come while the commander stands in the water", function()
		height = -50
		assert.same({ { builders = { "armck", "armcs" }, unknown = true } }, reach.Describe(TEAM, { { 300, 100 } }))
	end)

	it(
		"lists the spots that they do reach when those are fewer, and none for a ship of the team without any",
		function()
			units[4] = { def = SHIP, x = 100 }
			assert.same({
				{ builders = { "armck" }, reaches_only = { { 300, 100 } } },
				{ builders = { "armcs" }, reaches_only = {} },
			}, reach.Describe(TEAM, { { 300, 100 }, { 2000, 100 }, { 3000, 100 } }))
		end
	)

	it("counts a spot as reached when any builder of the type gets there", function()
		units[2] = { def = BOT, x = 200 }
		units[3] = { def = BOT, x = 1900 }
		local expected = { { builders = { "armcs" }, unknown = true } }
		assert.same(expected, reach.Describe(TEAM, { { 300, 100 }, { 2000, 100 } }))
	end)

	it("takes every place for reachable where the game has path finding switched off", function()
		env.GG.Disable_RequestPath = true
		units[2] = { def = BOT, x = 200 }
		assert.is_true(reach.CanBuildAt(2, 2000, 100))
		assert.is_nil(reach.Describe(TEAM, { { 2000, 100 } }))
	end)
end)
