local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MOVE, ATTACK, INSERT, REMOVE = 10, 20, 1, 2
local META = 4
local TANK, GUN = 1, 2
local TARGET = 50

describe("MCP bridge pursuits", function()
	local pursuits ---@type McpPursuits
	local queue ---@type table[] of unit 1
	local visible ---@type table<integer, number[]>
	local memory ---@type table?
	local last ---@type table?
	local frame ---@type integer
	local unitX ---@type number
	local unitDefID ---@type integer
	local enemies = {
		getLast = function()
			return last
		end,
	}

	local function attack()
		return { id = ATTACK, params = { TARGET }, tag = 7 }
	end

	---What the game does with the orders of one second.
	---@return string[] done
	local function tick(seconds)
		local done = {}
		for _ = 1, seconds or 1 do
			frame = frame + 30
			pursuits:tick(function()
				return true
			end, enemies, frame)
			for _, order in ipairs(pursuits.sent) do
				if order.commandID == INSERT then
					local p = order.params
					table.insert(queue, 1, { id = p[2], params = { p[4], p[5], p[6] }, tag = 100 })
					done[#done + 1] = (p[2] == MOVE and "move " or "shell ") .. p[4]
				else
					assert.equal(REMOVE, order.commandID)
					for _, tag in ipairs(order.params) do
						queue = table.filterArray(queue, function(command)
							return command.tag ~= tag
						end)
						done[#done + 1] = "remove " .. tag
					end
				end
			end
			pursuits.sent = {}
		end
		return done
	end

	before_each(function()
		queue, visible, memory, last = { attack() }, { [TARGET] = { 900, 500 } }, nil, nil
		frame, unitX, unitDefID = 3000, 100, TANK
		local env
		env = SpecEnv.new({
			Game = { gameSpeed = 30 },
			CMD = { MOVE = MOVE, ATTACK = ATTACK, INSERT = INSERT, REMOVE = REMOVE, OPT_META = META },
			UnitDefs = { [TANK] = { speed = 60, maxWeaponRange = 300 }, [GUN] = { speed = 0, maxWeaponRange = 300 } },
			includes = {
				["modules/mcp_bridge/enemy_memory.lua"] = {
					Get = function()
						return memory
					end,
				},
			},
			Spring = {
				GetUnitPosition = function(unitID)
					if unitID == 1 then
						return unitX, 0, 500
					elseif visible[unitID] then
						return visible[unitID][1], 0, visible[unitID][2]
					end
				end,
				GetUnitDefID = function()
					return unitDefID
				end,
				GetUnitCommands = function()
					return queue
				end,
				GetGroundHeight = function()
					return 0
				end,
				SendLuaRulesMsg = function(message)
					local OrderMessage = SpecEnv.include(env, "modules/mcp_bridge/order_message.lua")
					table.insert(pursuits.sent, (assert(OrderMessage.Decode(message))))
				end,
			},
		})
		pursuits = SpecEnv.include(env, "modules/mcp_bridge/pursuits.lua").new(0)
		pursuits.sent = {}
		pursuits:add({ 1 }, TARGET, false, frame)
	end)

	it("leads to where the target was last known, and takes up the attack when it is found", function()
		assert.same({}, tick(3))
		visible = {}
		assert.same({ "move 900" }, tick(3))
		visible = { [TARGET] = { 1500, 500 } }
		assert.same({ "remove 100" }, tick(3))
		visible = {}
		assert.same({ "move 1500" }, tick())
	end)

	it("drops the attack when the target is not where it was", function()
		tick(3)
		visible = {}
		tick(3)
		table.remove(queue, 1) -- arrived
		assert.same({ "remove 7" }, tick())
		assert.same({}, pursuits:export())
	end)

	it("goes for a target that was out of sight from the start", function()
		visible, last = {}, { x = 700, z = 500, frame = 10 }
		assert.same({ "move 700" }, tick(3))
	end)

	it("shells the place of a building, until it is seen to be gone or a minute has passed", function()
		visible, memory = {}, { x = 800, z = 500, frame = 10 }
		assert.same({ "shell 800" }, tick(100))
		unitX = 600
		assert.same({}, tick(59))
		assert.same({ "remove 100", "remove 7" }, tick(3))

		queue = { attack() }
		pursuits:add({ 1 }, TARGET, false, frame)
		tick(3)
		memory = nil
		assert.same({ "remove 100", "remove 7" }, tick(4))
	end)

	it("does not send a turret, and ends with the order", function()
		unitDefID = GUN
		tick(3)
		visible = {}
		assert.same({ "remove 7" }, tick())

		queue = { attack() }
		pursuits:add({ 1 }, TARGET, false, frame)
		pursuits:add({ 1 }, nil, false, frame)
		assert.same({}, tick(3))
		pursuits:add({ 1 }, TARGET, true, frame)
		queue = {}
		tick(3)
		assert.same({}, pursuits:export())
	end)
end)
