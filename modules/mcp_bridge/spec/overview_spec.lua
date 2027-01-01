local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MY_TEAM = 0
local TANK, PLANE, TURRET, FLAK, SILO, SOLAR, LASER = 1, 2, 3, 4, 5, 6, 7

describe("MCP bridge overview", function()
	local overview ---@type table
	local memories ---@type table[]
	local isOpen ---@type boolean whether the whole map is flat
	local path ---@type number[][]?
	local seen ---@type fun(x: number): boolean
	local getHeight, getSlope ---@type (fun(x: number, z: number): number), (fun(x: number, z: number): number)

	local function remember(unitDefID, x, z)
		memories[#memories + 1] = { unitID = #memories + 1, defID = unitDefID, x = x, y = 0, z = z, frame = 0 }
	end

	before_each(function()
		memories, path, isOpen = {}, nil, false
		seen = function()
			return true
		end
		getHeight = function()
			return 10
		end
		getSlope = function()
			return 0
		end
		local function makeUnitDef(name, fields)
			local unitDef = { name = name, speed = 0, weapons = {}, moveDef = { name = "bot" } }
			for key, value in pairs(fields) do
				unitDef[key] = value
			end
			return unitDef
		end
		local function armed(weaponDefID, onlyTargets)
			return { { weaponDef = weaponDefID, onlyTargets = onlyTargets } }
		end
		local gun =
			{ type = "Cannon", interceptor = 0, customParams = {}, range = 600, damages = { [0] = 100, [1] = 5 } }
		local env = SpecEnv.new({
			Game = { mapSizeX = 2048, mapSizeZ = 1536, gameSpeed = 30, armorTypes = { default = 0, vtol = 1 } },
			UnitDefs = {
				[TANK] = makeUnitDef("armstump", { speed = 50, moveDef = { name = "tank3" } }),
				[PLANE] = makeUnitDef("armfig", { speed = 200, canFly = true }),
				[TURRET] = makeUnitDef("corllt", { weapons = armed(1, { surface = true }) }),
				[FLAK] = makeUnitDef("corflak", { weapons = armed(1, { vtol = true }) }),
				[SILO] = makeUnitDef("corsilo", { weapons = armed(2, {}) }),
				[SOLAR] = makeUnitDef("corsolar", {}),
				[LASER] = makeUnitDef("corhlt", { weapons = armed(1, { notsub = true }) }),
			},
			WeaponDefs = {
				gun,
				{ type = "StarburstLauncher", interceptor = 0, customParams = {}, range = 70000, stockpile = true },
			},
			includes = {
				["modules/mcp_bridge/enemy_memory.lua"] = {
					GetAll = function()
						return memories
					end,
				},
			},
			Script = {},
			CallAsTeam = function(_, call, ...)
				return call(...)
			end,
			Spring = {
				GetGameFrame = function()
					return 0
				end,
				IsPosInLos = function(x)
					return seen(x)
				end,
				GetGroundHeight = function(x, z)
					return getHeight(x, z)
				end,
				GetGroundNormal = function(x, z)
					return 0, 1, 0, getSlope(x, z)
				end,
				GetUnitDefID = function(unitID)
					return unitID
				end,
				GetUnitPosition = function()
					return 0, 10, 0
				end,
				TestMoveOrder = function()
					return isOpen
				end,
				RequestPath = function(_, _, _, _, x, y, z)
					if isOpen then
						return {
							GetPathWayPoints = function()
								return { { x, y, z } }
							end,
						}
					end
					return path and {
						GetPathWayPoints = function()
							return path
						end,
					}
				end,
			},
		})
		overview = SpecEnv.include(env, "modules/mcp_bridge/overview.lua")
	end)

	it("draws what most of each cell is", function()
		getHeight = function(x)
			return x < 512 and -30 or x < 1024 and -10 or 10
		end
		getSlope = function(x, z)
			return x > 1536 and z < 512 and 0.3 or 0
		end

		local result = overview.GetOverview(MY_TEAM)

		assert.are.equal(512, result.cell)
		assert.are.same({ "~..^", "~...", "~..." }, result.terrain)
		assert.is_nil(result.enemies)
	end)

	it("counts the enemy guns that reach each cell, and marks other enemy buildings", function()
		remember(TURRET, 300, 300)
		remember(TURRET, 800, 300)
		remember(FLAK, 1800, 1400)
		remember(SILO, 1300, 1400)
		remember(SOLAR, 200, 1400)

		assert.are.same({ "221.", "11..", "b.bb" }, overview.GetOverview(MY_TEAM).enemies)
	end)

	it("measures the path to a place, and names the guns that cover it", function()
		remember(TURRET, 1000, 500)
		remember(TURRET, 2000, 1500)
		remember(FLAK, 1000, 0)
		path = { { 500, 0, 0 }, { 1000, 0, 0 }, { 1000, 0, 500 } }

		assert.are.same({
			reachable = true,
			length = 1500,
			seconds = 30,
			waypoints = { { 500, 0 }, { 1000, 0 }, { 1000, 500 } },
			guns = { corllt = 1 },
		}, overview.GetPath(MY_TEAM, TANK, 1000, 500))
	end)

	it("shows the detour that a move takes around guns", function()
		isOpen = true
		remember(TURRET, 1000, 200)
		local result = overview.GetPath(MY_TEAM, TANK, 2000, 200)
		assert.are.same({ corllt = 1 }, result.guns)
		assert.is_nil(result.detour.guns)
		assert.is_true(result.detour.length > result.length)
		assert.is_nil(overview.GetPath(MY_TEAM, TANK, 300, 200).detour)
	end)

	it("says when a place cannot be reached, and how near the path gets", function()
		path = { { 500, 0, 0 } }
		local short = overview.GetPath(MY_TEAM, TANK, 1000, 500)
		assert.is_false(short.reachable)
		assert.are.same({ { 500, 0 } }, short.waypoints)

		path = nil
		assert.are.same({ reachable = false }, overview.GetPath(MY_TEAM, TANK, 1000, 500))
	end)

	it("sends aircraft straight there", function()
		assert.are.same(
			{ reachable = true, length = 500, seconds = 3, waypoints = { { 300, 400 } } },
			overview.GetPath(MY_TEAM, PLANE, 300, 400)
		)
	end)

	it("names the anti-air that covers the way of an aircraft, also between its ends", function()
		remember(FLAK, 1000, 100)
		remember(TURRET, 1000, 100) -- may fire at aircraft too, but does next to nothing
		remember(LASER, 1000, 100)
		assert.are.same({ corflak = 1 }, overview.GetPath(MY_TEAM, PLANE, 2000, 0).guns)
	end)

	it("tells how much of the way is out of sight", function()
		seen = function(x)
			return x <= 1000
		end
		assert.are.equal(0.5, overview.GetPath(MY_TEAM, PLANE, 2000, 0).unseen)
	end)

	it("explains what it cannot measure", function()
		for _, params in ipairs({ { SOLAR, 100, 100 }, { TANK, -1, 100 }, { TANK, 100, 5000 } }) do
			local result, err = overview.GetPath(MY_TEAM, unpack(params))
			assert.is_nil(result)
			assert.is_string(err)
		end
	end)
end)
