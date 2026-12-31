local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local TURRET, CONSTRUCTOR = 1, 2
local FIGHT, REMOVE, REPAIR = 16, 2, 40
local TEAM = 3

describe("MCP bridge construction turrets", function()
	local Turrets ---@type table
	local queues ---@type table<integer, integer[]>
	local beingBuilt ---@type table<integer, boolean>
	local messages, given ---@type string[], table[]
	local env ---@type table

	before_each(function()
		queues, beingBuilt, messages, given = { [7] = {} }, {}, {}, {}
		env = SpecEnv.new({
			Game = { gameSpeed = 30, mapSizeX = 4000, mapSizeZ = 4000 },
			CMD = { FIGHT = FIGHT, REMOVE = REMOVE },
			UnitDefs = { [TURRET] = { speed = 0 }, [CONSTRUCTOR] = { speed = 40 } },
			includes = {
				["modules/mcp_bridge/unit_kinds.lua"] = {
					GetKind = function()
						return "builder"
					end,
				},
			},
			Spring = {
				GetTeamUnitsByDefs = function(teamID, defIDs)
					assert.equal(TEAM, teamID)
					assert.same({ TURRET }, defIDs)
					return table.sortedKeys(queues)
				end,
				GetUnitDefID = function(unitID)
					return unitID == 8 and CONSTRUCTOR or TURRET
				end,
				GetUnitIsBeingBuilt = function(unitID)
					return beingBuilt[unitID] or false
				end,
				GetUnitCommandCount = function(unitID)
					return #queues[unitID]
				end,
				GetUnitCurrentCommand = function(unitID, index)
					return queues[unitID][index], 0, index + 100
				end,
				GetUnitPosition = function()
					return 3000, 10, 1000
				end,
				GetGroundHeight = function()
					return 10
				end,
				SendLuaRulesMsg = function(message)
					messages[#messages + 1] = message
				end,
				GiveOrderToUnit = function(...)
					given[#given + 1] = { ... }
				end,
			},
		})
		Turrets = SpecEnv.include(env, "modules/mcp_bridge/turrets.lua")
	end)

	it("has a turret without orders look for work, and waits for that order to arrive", function()
		local sent = {}
		Turrets.Employ(TEAM, sent, 30)
		Turrets.Employ(TEAM, sent, 60)
		assert.equal(1, #messages)
		assert.same({
			teamID = TEAM,
			unitIDs = { 7 },
			commandID = FIGHT,
			params = { 2950, 10, 1050 },
			options = { "meta" },
		}, SpecEnv.include(env, "modules/mcp_bridge/order_message.lua").Decode(messages[1]))
		Turrets.Employ(TEAM, sent, 120)
		assert.equal(2, #messages)
	end)

	it("leaves alone those with orders, and those under construction", function()
		queues = { [7] = { REPAIR }, [9] = {} }
		beingBuilt[9] = true
		Turrets.Employ(TEAM, {}, 30)
		assert.same({}, messages)
	end)

	it("makes room for an order that is to come behind the search for work", function()
		queues = { [7] = { REPAIR, FIGHT }, [8] = { FIGHT }, [9] = { REPAIR }, [10] = {} }
		for unitID = 7, 10 do
			Turrets.MakeRoom(unitID)
		end
		assert.same({ { 7, REMOVE, { 102 }, 0 } }, given)
	end)
end)
