local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local TANK, FAST, PLANE, GUN = 1, 2, 3, 4
local MOVE, FIGHT, ATTACK = 10, 16, 20
local TEAM = 3

describe("MCP bridge pace", function()
	local env ---@type table
	local errands ---@type McpErrands
	local units ---@type table<integer, table>
	local frame ---@type integer
	local messages ---@type McpOrder[]
	local pace ---@type McpPace
	local contacts ---@type table[]

	local function add(unitID, def, x, queue)
		units[unitID] = { def = def, x = x, speedX = 1, queue = queue or { { FIGHT, 5000 } } }
	end

	---@param order table
	---@param unitIDs integer[]?
	local function give(order, unitIDs)
		order.commandID = order.commandID or FIGHT
		order.params = { order.x or 5000, 0, 1000 }
		errands:add(unitIDs or table.sortedKeys(units), order, frame)
	end

	local function getMarches()
		frame = frame + 30
		return errands:refresh(function(unitID)
			return units[unitID] ~= nil
		end, frame)
	end

	---@return table<integer, number> speeds that were set, by unit
	local function keep()
		messages = {}
		pace:keep(getMarches(), contacts, frame)
		local speeds = {}
		for _, message in ipairs(messages) do
			for _, unitID in ipairs(message.unitIDs) do
				speeds[unitID] = message.params[1]
			end
		end
		return speeds
	end

	before_each(function()
		units, frame, messages, contacts = {}, 3000, {}, {}
		env = SpecEnv.new({
			Game = { gameSpeed = 30, mapSizeX = 8000, mapSizeZ = 8000 },
			CMD = {},
			UnitDefs = {
				[TANK] = { speed = 40, maxWeaponRange = 300 },
				[FAST] = { speed = 90, maxWeaponRange = 200 },
				[PLANE] = { speed = 300, canFly = true, maxWeaponRange = 200 },
				[GUN] = { speed = 0, maxWeaponRange = 1300 },
			},
			includes = {
				["modules/mcp_bridge/enemy_groups.lua"] = {
					IsMoving = function(contact)
						return contact.isMoving == true
					end,
				},
				["modules/mcp_bridge/unit_kinds.lua"] = {
					GetSurfaceRange = function(unitDef)
						return unitDef.maxWeaponRange
					end,
				},
				["modules/mcp_bridge/standing_orders/troops.lua"] = {
					GetCrowdRadius = function()
						return 300
					end,
				},
			},
			Spring = {
				GetUnitCurrentCommand = function(unitID, index)
					local order = units[unitID].queue[index]
					if order then
						return order[1], 0, index, order[2], 0, 1000
					end
				end,
				GetGameFrame = function()
					return frame
				end,
				GetUnitDefID = function(unitID)
					return units[unitID].def
				end,
				GetUnitPosition = function(unitID)
					return units[unitID].x, 0, 1000
				end,
				GetUnitVelocity = function(unitID)
					return units[unitID].speedX, 0, 0
				end,
				GetUnitTransporter = function() end,
				GetUnitTeam = function(unitID)
					return units[unitID] and TEAM
				end,
				SendLuaRulesMsg = function(message)
					messages[#messages + 1] = SpecEnv.include(env, "modules/mcp_bridge/order_message.lua")
						.Decode(message)
				end,
			},
		})
		errands = SpecEnv.include(env, "modules/mcp_bridge/errands.lua").new()
		pace = SpecEnv.include(env, "modules/mcp_bridge/pace.lua").new(TEAM)
	end)

	it("has all go as fast as the slowest, but for aircraft", function()
		add(1, TANK, 1000)
		add(2, FAST, 1100)
		add(3, PLANE, 1100)
		assert.same({}, keep())
		give({ isTogether = true })
		assert.same({ [2] = 40 }, keep())
	end)

	it("slows those who are ahead, and lets those behind catch up", function()
		for unitID = 1, 6 do
			add(unitID, FAST, 1000)
		end
		add(7, TANK, 1000)
		units[1].x, units[2].x = 1600, 500
		give({ isTogether = true })
		local speeds = keep()
		assert.equal(20, speeds[1])
		assert.is_nil(speeds[2])
		assert.equal(40, speeds[3])
		-- the way back: who was ahead is behind now
		for unitID = 1, 7 do
			units[unitID].speedX = -1
		end
		speeds = keep()
		assert.equal(0, speeds[1])
		assert.equal(20, speeds[2])
	end)

	it("does not wait for a slow unit that is far off", function()
		add(1, FAST, 3000)
		add(2, FAST, 3000)
		add(3, FAST, 3000)
		add(4, TANK, 1000)
		give({ isTogether = true })
		assert.same({}, keep())
	end)

	it("lets each fight at its own speed once one has an enemy in reach, and closes up again after", function()
		add(1, TANK, 1000)
		add(2, FAST, 1000)
		give({ isTogether = true })
		contacts =
			{ { defID = GUN, x = 2000, z = 1000 }, { x = 1200, z = 1000 }, { defID = PLANE, x = 1000, z = 1000 } }
		assert.same({ [2] = 40 }, keep())
		contacts[1].x = 1450
		assert.same({ [2] = 0 }, keep())
		contacts = {}
		assert.same({}, keep())
		keep()
		keep()
		assert.same({ [2] = 40 }, keep())
	end)

	it("lets go of units that got there or have another order", function()
		add(1, TANK, 1000)
		add(2, FAST, 1000)
		add(3, FAST, 1000)
		give({ isTogether = true })
		keep()
		units[2].queue = { { MOVE, 100 } }
		assert.same({ [2] = 0, [3] = 40 }, keep())
		give({}, { 3 })
		assert.same({ [3] = 0 }, keep())
	end)

	it("keeps them together over several legs, also while they attack on the way", function()
		add(1, TANK, 1000, { { FIGHT, 2000 }, { FIGHT, 5000 } })
		add(2, FAST, 1000, { { ATTACK, 77 }, { FIGHT, 5000 } })
		give({ isTogether = true, x = 2000 })
		give({ isTogether = true, isQueued = true })
		keep()
		assert.same({ [2] = 40 }, keep())
	end)

	it("counts an order that nothing is to call off for as long as it is in the queue", function()
		add(1, TANK, 1000)
		give({ isCommitted = true })
		give({ isQueued = true, x = 7000 })
		frame = frame + 900
		assert.is_true(errands:isCommitted(1))
		units[1].queue = { { FIGHT, 7000 } }
		assert.is_false(errands:isCommitted(1))
		units[1].queue = { { FIGHT, 5000 } }
		give({})
		assert.is_false(errands:isCommitted(1))
	end)

	it("limits the speed in synced code until it is told otherwise, or hears nothing more", function()
		local wanted = {}
		env.Spring.GetUnitMoveTypeData = function()
			return { name = "ground", maxSpeed = 90 }
		end
		env.Spring.ValidUnitID = function()
			return true
		end
		env.Spring.GetUnitIsDead = function()
			return false
		end
		env.Spring.MoveCtrl = {
			IsEnabled = function()
				return false
			end,
			SetGroundMoveTypeData = function(unitID, key, value)
				assert.equal("maxWantedSpeed", key)
				wanted[unitID] = value
			end,
		}
		local limits = SpecEnv.include(env, "modules/mcp_bridge/pace.lua").NewLimits()
		limits:set({ 1, 2 }, 40, 0)
		assert.same({ 40, 40 }, wanted)
		limits:set({ 2, 3 }, 0, 10)
		assert.same({ 40, 90 }, wanted)
		wanted = {}
		limits:apply(20)
		assert.same({ 40 }, wanted)
		limits:apply(150)
		assert.same({ 90 }, wanted)
		wanted = {}
		limits:apply(155)
		assert.same({}, wanted)
	end)
end)
