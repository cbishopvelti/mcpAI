local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MY_TEAM = 0
local COMMANDER, BUILDER, SCOUT, PLANE, TURRET, BOT = 1, 2, 3, 4, 5, 6

describe("MCP routes", function()
	local routes ---@type table
	local units ---@type table<integer, { def: integer, x: number, z: number }>
	local memories, visible, remembered ---@type table[], table[], table[]
	local path ---@type number[][]?
	local searches ---@type table[]
	local queue ---@type table[]
	local advantage ---@type number?
	local weighed ---@type integer how many enemies
	local isOpen ---@type boolean whether units can leave the path

	before_each(function()
		units = { [11] = { def = COMMANDER, x = 0, z = 0 } }
		memories, visible, remembered, queue, searches = {}, {}, {}, {}, {}
		path, advantage, weighed, isOpen = nil, 0.5, 0, false
		local function walker(name, metalCost)
			return { name = name, speed = 40, metalCost = metalCost, moveDef = { name = "bot" }, range = 300 }
		end
		local env = SpecEnv.new({
			GG = {},
			Game = { gameSpeed = 30, mapSizeX = 8192, mapSizeZ = 8192 },
			Script = {},
			CallAsTeam = function(_, call, ...)
				return call(...)
			end,
			UnitDefs = {
				[COMMANDER] = walker("armcom", 2700),
				[BUILDER] = table.merge(walker("armck", 110), { buildDistance = 130 }),
				[SCOUT] = walker("armflea", 20),
				[PLANE] = { name = "armthund", speed = 200, canFly = true, metalCost = 150, range = 0 },
				[TURRET] = { name = "corllt", speed = 0, range = 400 },
				[BOT] = walker("corak", 40),
			},
			includes = {
				["modules/mcp_bridge/enemy_memory.lua"] = {
					GetAll = function()
						return memories
					end,
				},
				["modules/mcp_bridge/enemy_groups.lua"] = {
					IsMoving = function(contact)
						return contact.isMoving or false
					end,
				},
				["modules/mcp_bridge/strength.lua"] = {
					Weigh = function(_, threats)
						weighed = #threats
						return advantage
					end,
				},
				["modules/mcp_bridge/unit_kinds.lua"] = {
					GetRangeAgainst = function(unitDef, isAircraft)
						return isAircraft and 0 or unitDef.range
					end,
				},
			},
			Spring = {
				GetGameFrame = function()
					return 10000
				end,
				GetGroundHeight = function()
					return 0
				end,
				GetUnitDefID = function(unitID)
					return units[unitID].def
				end,
				GetUnitPosition = function(unitID)
					return units[unitID].x, 0, units[unitID].z
				end,
				GetUnitCommands = function()
					return queue
				end,
				TestMoveOrder = function()
					return isOpen
				end,
				IsPosInLos = function()
					return false
				end,
				RequestPath = function(_, x, _, z, toX, _, toZ)
					searches[#searches + 1] = { x, z, toX, toZ }
					return {
						GetPathWayPoints = function()
							return path or { { toX, 0, toZ } }
						end,
					}
				end,
			},
		})
		routes = SpecEnv.include(env, "modules/mcp_bridge/routes.lua")
	end)

	local enemies = {
		getVisible = function()
			return visible
		end,
		getRemembered = function()
			return remembered
		end,
	}

	local function check(x, z, unitIDs, wish)
		return routes.Check(MY_TEAM, routes.NewPlan(enemies), unitIDs or { 11 }, x, z, wish or { isQueued = false })
	end

	it("says nothing of a way without danger", function()
		assert.is_nil(check(4000, 0))
	end)

	it("names the enemies that cover the way, and where that begins", function()
		memories =
			{ { unitID = 1, defID = TURRET, x = 2000, z = 0 }, { unitID = 2, defID = TURRET, x = 2000, z = 900 } }
		visible = {
			{ unitID = 3, defID = BOT, x = 3000, z = 500 }, -- comes 300 nearer than its range
			{ unitID = 4, x = 3000, z = 500, isMoving = true },
			{ unitID = 5, x = 3000, z = 500 }, -- a dot that stands
		}
		remembered = {
			{ unitID = 6, defID = BOT, x = 3500, z = 0, frame = 9000 },
			{ unitID = 7, defID = BOT, x = 3500, z = 0, frame = 1000 }, -- long ago
		}
		assert.same({
			length = 4000,
			direct = 4000,
			enemies = { corllt = 1, corak = 2, unknown = 1 },
			advantage = 0.5,
			danger_at = { 1600, 0 },
		}, check(4000, 0))
	end)

	it("leaves out enemies that the units beat, and those that reach them where they start", function()
		memories = { { unitID = 1, defID = TURRET, x = 2000, z = 0 } }
		advantage = 1.6
		assert.is_nil(check(4000, 0))
		advantage = nil
		assert.is_nil(check(4000, 0))
		advantage = 0.5
		memories[1].x = 200
		assert.is_nil(check(4000, 0))
	end)

	it("tells of a detour, and of a place that the units do not get to", function()
		path = { { 0, 0, 3000 }, { 2000, 0, 3000 }, { 2000, 0, 0 } }
		assert.same({ length = 8000, direct = 2000 }, check(2000, 0))
		path = { { 1000, 0, 0 } }
		assert.same({ length = 1000, direct = 2000, stops_at = { 1000, 0 } }, check(2000, 0))
	end)

	it("sends units around enemies, and tells what is left of the danger", function()
		isOpen = true
		memories = { { unitID = 1, defID = TURRET, x = 2000, z = 0 } }
		local route, ways = check(4000, 0)
		assert.same({ corllt = 1 }, route.avoids)
		assert.is_nil(route.enemies)
		assert.equal(4000, route.shortest)
		assert.is_true(route.length > 4000)
		assert.same({ 11 }, ways[1].unitIDs)
		assert.is_true(#ways[1].waypoints > 0)

		-- one waits at the goal
		memories[2] = { unitID = 2, defID = TURRET, x = 4000, z = 300 }
		route = check(4000, 0)
		assert.same({ { corllt = 1 }, { corllt = 1 } }, { route.avoids, route.enemies })
	end)

	it("keeps to the shortest way when asked, when strong enough, or when the group may not leave its area", function()
		isOpen = true
		memories = { { unitID = 1, defID = TURRET, x = 2000, z = 0 } }
		local route, ways = check(4000, 0, nil, { isShortest = true })
		assert.same({ corllt = 1 }, route.enemies)
		assert.same({}, ways)
		route, ways = check(4000, 0, nil, {
			mayGo = function()
				return false
			end,
		})
		assert.same({ corllt = 1 }, route.enemies)
		assert.same({}, ways)
		advantage = 2
		route, ways = check(4000, 0)
		assert.is_nil(route)
		assert.same({}, ways)
	end)

	it("tells builders of danger only, and not of what starts beyond where they stop", function()
		units[11].def = BUILDER
		path = { { 0, 0, 3000 }, { 2000, 0, 3000 }, { 2000, 0, 0 } }
		assert.is_nil(check(2000, 0, nil, { isWork = true }))
		path, memories = nil, { { unitID = 1, defID = TURRET, x = 4300, z = 0 } } -- covers the last 100 elmos
		assert.is_nil(check(4000, 0, nil, { isWork = true }))
		memories[1].x = 4000
		assert.same({ corllt = 1 }, check(4000, 0, nil, { isWork = true }).enemies)
	end)

	it("spares scouts the warning", function()
		units[11].def = SCOUT
		memories = { { unitID = 1, defID = TURRET, x = 2000, z = 0 } }
		assert.is_nil(check(4000, 0))
		units[11].def = BUILDER
		assert.is_table(check(4000, 0))
	end)

	it("looks at units that start apart, and gives the worst", function()
		units[12] = { def = BUILDER, x = 0, z = 5000 }
		units[13] = { def = BUILDER, x = 10, z = 5010 }
		memories = { { unitID = 1, defID = TURRET, x = 1000, z = 5000 } }
		local route = check(4000, 5000, { 11, 12, 13 })
		assert.same({ 12, 13 }, route.unit_ids)
		assert.equal(2, #searches)
		assert.equal(1, weighed)
	end)

	it("starts a queued order where the one before it ends, and searches the same path once", function()
		local plan = routes.NewPlan(enemies)
		queue = { { params = { 700, 0, 800 } } }
		routes.Check(MY_TEAM, plan, { 11 }, 4000, 0, { isQueued = true })
		routes.Check(MY_TEAM, plan, { 11 }, 4000, 0, { isQueued = true })
		routes.NoteEnd(plan, { 11 }, 4000, 0)
		routes.Check(MY_TEAM, plan, { 11 }, 5000, 0, { isQueued = true })
		assert.same({ { 700, 800, 4000, 0 }, { 4000, 0, 5000, 0 } }, searches)
	end)

	it("ends the search after so many paths", function()
		local plan = routes.NewPlan(enemies)
		for i = 1, 30 do
			routes.Check(MY_TEAM, plan, { 11 }, i * 100, 0, { isQueued = false })
		end
		assert.equal(20, #searches)
	end)

	it("lets aircraft pass what hits only the ground, without a search", function()
		units[11].def = PLANE
		memories = { { unitID = 1, defID = TURRET, x = 2000, z = 0 } }
		assert.is_nil(check(4000, 0))
		assert.same({}, searches)
	end)
end)
