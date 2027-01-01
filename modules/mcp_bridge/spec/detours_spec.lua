local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("MCP detours", function()
	local detours ---@type table
	local isWall ---@type fun(x: number, z: number): boolean
	local tested ---@type integer

	before_each(function()
		tested = 0
		isWall = function()
			return false
		end
		local env = SpecEnv.new({
			Game = { mapSizeX = 8192, mapSizeZ = 8192 },
			Script = { ALL_ACCESS_TEAM = -2 },
			CallAsTeam = function(_, call, ...)
				return call(...)
			end,
			Spring = {
				GetGroundHeight = function()
					return 0
				end,
				TestMoveOrder = function(_, x, _, z)
					tested = tested + 1
					return not isWall(x, z)
				end,
			},
		})
		detours = SpecEnv.include(env, "modules/mcp_bridge/detours.lua")
	end)

	local function getLength(points)
		local length = 0
		for i = 2, #points do
			local x, z = points[i][1] - points[i - 1][1], points[i][3] - points[i - 1][3]
			length = length + math.sqrt(x * x + z * z)
		end
		return length
	end

	local function straight(from, to)
		return { from, to }
	end

	local FROM, TO = { 500, 0, 4000 }, { 7500, 0, 4000 }
	local BOT, PLANE = { id = 1, moveDef = { name = "bot" } }, { id = 2, canFly = true }

	local function find(zones, unitDef, findPath)
		return detours.Find(unitDef or BOT, FROM, TO, { FROM, TO }, zones, findPath or straight, getLength)
	end

	---How near the way gets to a place.
	local function getNearest(points, x, z)
		local nearest = math.huge
		for i = 2, #points do
			for share = 0, 1, 0.01 do
				local offsetX = points[i - 1][1] + (points[i][1] - points[i - 1][1]) * share - x
				local offsetZ = points[i - 1][3] + (points[i][3] - points[i - 1][3]) * share - z
				nearest = math.min(nearest, math.sqrt(offsetX ^ 2 + offsetZ ^ 2))
			end
		end
		return nearest
	end

	it("goes around an enemy with few waypoints", function()
		local waypoints, points = find({ { x = 4000, z = 4200, reach = 800 } })
		assert.is_true(#waypoints >= 1 and #waypoints <= 5)
		assert.is_true(getNearest(points, 4000, 4200) >= 800)
		assert.is_true(getLength(points) < 8200)
		assert.same({ FROM, TO }, { points[1], points[#points] })
	end)

	it("goes through a gap in a wall, and over the wall with aircraft", function()
		isWall = function(x, z)
			return x > 3800 and x < 4200 and not (z > 3800 and z < 4200) and z < 6800
		end
		local zones = { { x = 4000, z = 4000, reach = 600 } }
		local _, points = find(zones)
		assert.is_true(getNearest(points, 4000, 7000) < 500)
		_, points = find(zones, PLANE)
		assert.is_true(getNearest(points, 4000, 4000) >= 600)
		assert.is_true(getNearest(points, 4000, 4000) < 1200)
	end)

	it("finds none when nothing is on the way, when all ways are covered, or when it would be far too long", function()
		assert.is_nil(find({ { x = 4000, z = 7000, reach = 800 } }))
		assert.equal(0, tested)
		assert.is_nil(find({ { x = 4000, z = 4000, reach = 8000 } }))
		assert.is_nil(find({ { x = 4000, z = 4000, reach = 800 } }, BOT, function(from, to)
			return { from, { 4000, 0, 40000 }, to } -- as the engine finds its way
		end))
		assert.is_nil(find({ { x = 4000, z = 4000, reach = 800 } }, BOT, function() end))
	end)

	it("takes a way with less danger where one without is missing", function()
		-- the goal itself is covered
		local _, points = find({ { x = 7500, z = 4000, reach = 600 }, { x = 4000, z = 4000, reach = 1200 } })
		assert.is_true(getNearest(points, 4000, 4000) >= 1200)
	end)

	it("remembers the terrain", function()
		find({ { x = 4000, z = 4200, reach = 800 } })
		local before = tested
		assert.is_true(before > 0)
		find({ { x = 4000, z = 4200, reach = 800 } })
		assert.equal(before, tested)
	end)
end)
