local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local COMMANDER, BUILDER = 1, 2
local STOP, INSERT, REMOVE, MOVE, FIGHT, CLOAK, META = 0, 1, 2, 10, 16, 37382, 4
local ID = 11

describe("MCP standing order evade", function()
	local evade, troops, order, member ---@type table, table, table, table
	local unit ---@type { def: integer, x: number, z: number, health: number, isCloaked: boolean }
	local queue, sent, reports ---@type table[], table[], string[]
	local enemy ---@type { x: number, z: number }? a strong one
	local remembered ---@type { x: number, z: number, frame: integer }? an army that went out of sight
	local enough ---@type number?
	local energy ---@type number
	local isCommitted ---@type boolean
	local detour ---@type number[][]?

	before_each(function()
		unit = { def = COMMANDER, x = 4000, z = 1000, health = 1, isCloaked = false }
		queue = { { id = FIGHT, tag = 7, params = { 5000, 0, 1000 }, options = {} } }
		remembered = nil
		sent, reports, enemy, enough, energy, isCommitted, detour = {}, {}, nil, nil, 9000, false, nil
		local function isNear(x, z)
			return enemy ~= nil and math.distance2dSquared(x, z, enemy.x, enemy.z) < 1000 ^ 2
		end
		local env = SpecEnv.new({
			CMD = { STOP = STOP, INSERT = INSERT, REMOVE = REMOVE, MOVE = MOVE, OPT_META = META },
			GameCMD = { WANT_CLOAK = CLOAK },
			Game = { gameSpeed = 30, mapSizeX = 8000, mapSizeZ = 8000, maxUnits = 32000 },
			UnitDefs = {
				[COMMANDER] = {
					name = "armcom",
					speed = 40,
					metalCost = 2700,
					maxWeaponRange = 300,
					canCloak = true,
					cloakCost = 100,
					cloakCostMoving = 1000,
				},
				[BUILDER] = { name = "armck", speed = 40, metalCost = 110 },
			},
			includes = {
				["modules/mcp_bridge/game_facts.lua"] = {
					IsExtractor = function()
						return false
					end,
				},
				["modules/mcp_bridge/enemy_memory.lua"] = {
					GetAll = function()
						return {}
					end,
				},
				["modules/mcp_bridge/commander_watch.lua"] = {
					THREAT_METAL = 400,
					FindThreat = function(_, _, among, x, z, metal)
						enough = metal
						if among[1] then
							return among[1], math.distance2dSquared(x, z, among[1].x, among[1].z) < 1000 ^ 2
						end
						return enemy, isNear(x, z)
					end,
				},
				["modules/mcp_bridge/flight.lua"] = {
					Forget = function() end,
					FindDanger = function(_, _, x, z)
						return isNear(x, z) and enemy or nil
					end,
					FindRefuge = function(_, _, _, _, isSafe)
						return isSafe(1000, 1000) and { 1000, 0, 1000 } or nil
					end,
					GetWayOut = function(x, z)
						return { x - 900, 0, z }
					end,
				},
				["modules/mcp_bridge/routes.lua"] = {
					CanTell = function()
						return true
					end,
					Find = function(_, from, to)
						return { from, to }
					end,
					GetEnemies = function()
						return {}
					end,
					FindDetour = function()
						return detour
					end,
				},
			},
			Spring = {
				GetGroundHeight = function()
					return 0
				end,
				GetUnitDefID = function()
					return unit.def
				end,
				GetUnitPosition = function()
					return unit.x, 0, unit.z
				end,
				GetUnitHealth = function()
					return unit.health * 1000, 1000
				end,
				GetUnitCommands = function()
					return queue
				end,
				IsPosInLos = function()
					return false
				end,
				GetUnitIsCloaked = function()
					return unit.isCloaked
				end,
				GetTeamResources = function()
					return energy, 10000
				end,
			},
		})
		evade = SpecEnv.include(env, "modules/mcp_bridge/standing_orders/evade.lua")
		member = { unitID = ID }
		troops = {
			teamID = 0,
			frame = 3000,
			members = { member },
			orders = {},
			enemies = {
				getVisible = function()
					return {}
				end,
				getRemembered = function()
					return { remembered }
				end,
			},
			isCommitted = function()
				return isCommitted
			end,
			command = function(_, commandID, params)
				sent[#sent + 1] = { commandID, params }
				if commandID == INSERT then
					table.insert(queue, params[1] + 1, {
						id = params[2],
						tag = 100 + troops.frame + params[1],
						params = { params[4], params[5], params[6] },
						options = { meta = params[3] == META },
					})
				elseif commandID == REMOVE then
					queue = table.filterArray(queue, function(command)
						return not table.contains(params, command.tag)
					end)
				elseif commandID == STOP then
					queue = {}
				end
			end,
			report = function(kind, name)
				reports[#reports + 1] = kind .. ":" .. name
			end,
		}
		order = evade.read({}, 0)
	end)

	local function tick(seconds)
		sent = {}
		for _ = 1, seconds or 1 do
			troops.frame = troops.frame + 30
			evade.tick(troops, order)
		end
		return sent
	end

	local function arrive()
		while queue[1] and queue[1].options.meta do
			unit.x, unit.z = queue[1].params[1], queue[1].params[3]
			table.remove(queue, 1)
		end
	end

	local function ids()
		return table.map(queue, function(command)
			return command.id
		end)
	end

	it("reads its settings", function()
		assert.same({ cloak = true }, evade.read({}))
		assert.same({ x = 1, z = 2, cloak = false }, evade.read({ x = 1, z = 2, cloak = false }))
		assert.is_nil(evade.read({ x = 1 }))
		assert.is_nil(evade.read({ cloak = 1 }))
	end)

	it("runs and cloaks when enemies come, and goes on with its orders once it is calm", function()
		assert.same({}, tick())
		enemy = { x = 4500, z = 1000 }
		assert.same({ { INSERT, { 0, MOVE, META, 1000, 0, 1000 } }, { CLOAK, { 1 } } }, tick())
		assert.same({ "evade:armcom" }, reports)
		assert.same({ MOVE, FIGHT }, ids())
		assert.same({ ID }, evade.describe(troops, order).evading)
		assert.same({}, tick(3))
		arrive()
		tick(3)
		assert.same({ MOVE, FIGHT }, ids()) -- it waits there, because its order leads to the enemy
		enemy = nil
		tick(14)
		assert.is_true(evade.isStandingBy(member))
		tick(2)
		assert.same({ FIGHT }, ids())
		assert.same({ CLOAK, { 0 } }, sent[1])
		assert.is_false(evade.isStandingBy(member))
		assert.equal(1, #reports)
	end)

	it("does not go back to where the enemies just were", function()
		enemy = { x = 4900, z = 1000 }
		tick()
		arrive()
		enemy, remembered = nil, { x = 5000, z = 1000, frame = troops.frame }
		tick(50)
		assert.is_true(evade.isStandingBy(member))
		remembered.frame = 0
		tick(20)
		assert.is_false(evade.isStandingBy(member))
		assert.equal(FIGHT, queue[1].id)
	end)

	it("keeps an order that comes meanwhile for later", function()
		enemy = { x = 4500, z = 1000 }
		tick()
		queue = { { id = MOVE, tag = 8, params = { 100, 0, 100 }, options = {} } }
		tick(2)
		assert.same({ 1000, 100 }, { queue[1].params[1], queue[2].params[1] })
	end)

	it("goes to the place that it was given, around other enemies, unless enemies are there too", function()
		order = evade.read({ x = 2000, z = 3000 }, 0)
		detour = { { 3000, 0, 2000 } }
		enemy = { x = 4500, z = 1000 }
		tick()
		assert.same({ 3000, 2000, FIGHT }, { queue[1].params[1], queue[2].params[1], queue[3].id })
		enemy = { x = 2500, z = 3000 }
		unit.x, unit.z, detour = 3300, 3000, nil
		tick()
		assert.same({ 1000, FIGHT }, { queue[1].params[1], queue[2].id })
	end)

	it("runs straight away with nowhere safe", function()
		enemy = { x = 4500, z = 1000 }
		order = evade.read({}, 0)
		troops.orders = { stay_within = { x = 4000, z = 1000, radius = 1500 } } -- the refuge is outside
		tick()
		assert.same({ 3100, 0, 1000 }, queue[1].params)
	end)

	it("drops its orders when the enemy stays where they lead", function()
		enemy = { x = 4500, z = 1000 }
		tick()
		arrive()
		tick(95)
		assert.same({}, queue)
		assert.is_false(evade.isStandingBy(member))
	end)

	it("cloaks only with energy to spare, and leaves a cloak that was on already", function()
		local function getCloak()
			for _, command in ipairs(tick()) do
				if command[1] == CLOAK then
					return command[2][1]
				end
			end
		end
		energy = 7000 -- enough to stand, not to run
		enemy = { x = 4500, z = 1000 }
		assert.is_nil(getCloak())
		arrive()
		assert.equal(1, getCloak())
		energy = 3100 -- it goes on until the reserve is reached
		assert.is_nil(getCloak())
		energy = 2000
		assert.equal(0, getCloak())
		evade.stop(troops)
		energy, unit.isCloaked, unit.x = 9000, true, 4000
		assert.same({ INSERT }, { tick()[1][1], (sent[2] or {})[1] })
	end)

	it("runs from hits that it cannot see the source of, when it is hurt", function()
		unit.health = 0.45
		tick()
		assert.same({}, reports)
		unit.health = 0.4
		tick()
		assert.same({ "evade:armcom" }, reports)
	end)

	it("takes less to frighten a hurt or an unarmed unit", function()
		tick()
		assert.equal(400, enough)
		unit.health = 0.5
		tick()
		assert.equal(200, enough)
		unit.def = BUILDER
		tick()
		assert.equal(0.5, enough)
	end)

	it("leaves a unit alone that a person or a committed order has, or that retreats", function()
		enemy = { x = 4500, z = 1000 }
		isCommitted = true
		assert.same({}, tick())
		isCommitted, member.direct = false, { isByPerson = true }
		assert.same({}, tick())
		member.direct = { isByPerson = false }
		assert.is_true(#tick() > 0)
		member.retreat = "away"
		tick()
		assert.same({ FIGHT }, ids())
		assert.is_false(evade.isStandingBy(member))
	end)
end)
