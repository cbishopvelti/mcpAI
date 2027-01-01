local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MY_TEAM = 0
local BUILDER, TURRET, FACTORY, BOT = 1, 2, 3, 4
local MOVE, RECLAIM, REPAIR, REMOVE, INSERT, META = 10, 90, 40, 2, 1, 4
local ID = 11

describe("MCP builders that flee", function()
	local flight, OrderMessage ---@type table, table
	local units ---@type table<integer, { def: integer, x: number, z: number }>
	local memories, contacts ---@type table[], table[]
	local queue ---@type table[]
	local sent ---@type table[]
	local frame ---@type integer
	local mayGo ---@type boolean

	before_each(function()
		units = {
			[ID] = { def = BUILDER, x = 4000, z = 1000 },
			[21] = { def = FACTORY, x = 1000, z = 1000 },
			[22] = { def = TURRET, x = 6000, z = 1000 },
		}
		memories, contacts, sent, frame, mayGo = {}, {}, {}, 0, true
		queue = { { id = RECLAIM, tag = 7, params = { 4000, 0, 1000, 300 }, options = {} } }
		local env = SpecEnv.new({
			GG = {},
			CMD = { MOVE = MOVE, RECLAIM = RECLAIM, REMOVE = REMOVE, INSERT = INSERT, OPT_META = META },
			Game = { gameSpeed = 30, mapSizeX = 8000, mapSizeZ = 8000 },
			UnitDefs = {
				[BUILDER] = { name = "armck", speed = 40, range = 0 },
				[TURRET] = { name = "armllt", speed = 0, range = 400 },
				[FACTORY] = { name = "armlab", speed = 0, isFactory = true, range = 0 },
				[BOT] = { name = "corak", speed = 80, range = 200 },
			},
			includes = {
				["modules/mcp_bridge/enemy_memory.lua"] = {
					GetAll = function()
						return memories
					end,
				},
				["modules/mcp_bridge/enemy_groups.lua"] = {
					IsMoving = function(contact)
						return contact.speedX ~= nil
					end,
				},
				["modules/mcp_bridge/unit_kinds.lua"] = {
					GetKind = function(unitDefID)
						return unitDefID == TURRET and "combat" or "factory"
					end,
					GetRangeAgainst = function(unitDef)
						return unitDef.range
					end,
				},
			},
			Spring = {
				GetGameFrame = function()
					return frame
				end,
				GetGroundHeight = function()
					return 0
				end,
				GetTeamUnits = function()
					return table.sortedKeys(units)
				end,
				GetUnitTeam = function(unitID)
					return units[unitID] and MY_TEAM
				end,
				GetUnitDefID = function(unitID)
					return units[unitID].def
				end,
				GetUnitIsDead = function()
					return false
				end,
				GetUnitIsBeingBuilt = function()
					return false
				end,
				GetUnitPosition = function(unitID)
					local unit = units[unitID]
					if unit then
						return unit.x, 0, unit.z
					end
				end,
				GetUnitCommands = function()
					return queue
				end,
				SendLuaRulesMsg = function(message)
					local order = OrderMessage.Decode(message)
					sent[#sent + 1] = { order.commandID, order.params }
				end,
			},
		})
		OrderMessage = SpecEnv.include(env, "modules/mcp_bridge/order_message.lua")
		flight = SpecEnv.include(env, "modules/mcp_bridge/flight.lua")
		flight.Watch(MY_TEAM, { ID, 21 })
	end)

	local function tick(seconds)
		sent, frame = {}, frame + (seconds or 1) * 30
		flight.Tick(MY_TEAM, contacts, function()
			return mayGo
		end, frame)
		return sent
	end

	---As the engine does with what was sent.
	local function step(x, z)
		table.insert(queue, 1, { id = MOVE, tag = 8, params = { x, 0, z }, options = { meta = true } })
	end

	local function moveTo(x, z)
		return { INSERT, { 0, MOVE, META, x, 0, z } }
	end

	it("leaves them at work while no armed enemy is near", function()
		assert.same({}, tick())
		contacts =
			{ { unitID = 1, defID = BOT, x = 5500, z = 1000 }, { unitID = 2, defID = BUILDER, x = 4100, z = 1000 } }
		assert.same({}, tick())
		contacts = { { unitID = 1, defID = BOT, x = 4500, z = 1000, speedX = 50, speedZ = 0 } } -- on its way out
		assert.same({}, tick())
	end)

	it("sends them to a building away from the enemy, and back to work once it is calm", function()
		contacts = { { unitID = 1, defID = BOT, x = 4900, z = 1000 } }
		assert.same({ moveTo(1150, 1000) }, tick())
		step(1150, 1000)
		units[ID].x = 2500
		contacts = {}
		assert.same({}, tick())
		-- it has arrived, and waits there
		units[ID].x = 1150
		table.remove(queue, 1)
		assert.same({ moveTo(1150, 1000) }, tick())
		step(1150, 1000)
		assert.same({}, tick(12))
		assert.same({ { REMOVE, { 8 } } }, tick(1))
		table.remove(queue, 1)
		assert.same({}, tick())
	end)

	it("runs straight away from the enemy without a safe building", function()
		memories = { { unitID = 5, defID = TURRET, x = 1000, z = 1000 } } -- the factory is in its reach
		contacts = { { unitID = 1, defID = BOT, x = 4900, z = 1000 } }
		assert.same({ moveTo(3100, 1000) }, tick())
		mayGo = false
		assert.same({}, tick())
	end)

	it("picks another way when the enemy comes after them", function()
		contacts = { { unitID = 1, defID = BOT, x = 4900, z = 1000 } }
		tick()
		step(1150, 1000)
		units[ID].x = 1500
		contacts[1].x = 600
		assert.same({ { REMOVE, { 8 } }, moveTo(5850, 1000) }, tick())
	end)

	it("counts a hit by someone unseen", function()
		flight.OnHit(ID, nil)
		assert.same({ moveTo(5850, 1000) }, tick()) -- the nearest building
	end)

	it("ends the reclaim orders when the danger stays", function()
		memories = { { unitID = 5, defID = TURRET, x = 4400, z = 1000 } }
		table.insert(queue, 1, { id = RECLAIM, tag = 6, params = { 40000 }, options = { internal = true } })
		assert.same({ moveTo(1150, 1000) }, tick())
		step(1150, 1000)
		units[ID].x = 1150
		assert.same({}, tick(60))
		assert.same({ { REMOVE, { 7, 6, 8 } } }, tick(31))
	end)

	it("sends them off on their way around enemies too", function()
		contacts = { { unitID = 1, defID = BOT, x = 4900, z = 1000 } }
		queue = { { id = MOVE, tag = 1, params = { 1, 0, 1 }, options = {} }, queue[1] }
		assert.same({ moveTo(1150, 1000) }, tick())
	end)

	it("lets go of units with other orders", function()
		contacts = { { unitID = 1, defID = BOT, x = 4900, z = 1000 } }
		queue = { { id = REPAIR, tag = 1, params = { 1 }, options = {} }, queue[1] }
		assert.same({}, tick()) -- the reclaiming comes later
		assert.is_table(flight.Export(MY_TEAM)[ID])
		queue = {}
		tick(3)
		assert.same({}, flight.Export(MY_TEAM))
	end)
end)
