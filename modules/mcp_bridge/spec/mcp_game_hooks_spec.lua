local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local SILO, TANK = 1, 2
local STOCKPILE = 100

describe("MCP Game Hooks", function()
	local gadget ---@type table<string, any>
	local GG ---@type table<string, any>
	local target ---@type integer of the silo
	local presses ---@type integer
	local names ---@type table<string, string>

	before_each(function()
		gadget, GG, target, presses, names = {}, {}, 10, 0, {}
		local stockpileGadget = {}
		-- as luarules/gadgets/unit_stockpile_limit.lua
		function stockpileGadget:AllowCommand(_, _, _, commandID, _, options, _, _, fromSynced, fromLua)
			assert.are.equal(STOCKPILE, commandID)
			assert.is_false(fromSynced or fromLua)
			local count = options.shift and (options.ctrl and 100 or 5) or options.ctrl and 20 or 1
			target = math.max(0, math.min(target + (options.right and -count or count), 200))
			presses = presses + 1
		end
		local env = SpecEnv.new({
			gadget = gadget,
			GG = GG,
			CMD = { STOCKPILE = STOCKPILE },
			gadgetHandler = {
				IsSyncedCode = function()
					return true
				end,
				FindGadget = function(_, name)
					return name == "Stockpile control" and stockpileGadget or nil
				end,
			},
			Spring = {
				FindUnitCmdDesc = function(unitID)
					return unitID == SILO and 4 or nil
				end,
				GetUnitCmdDescs = function()
					return { { name = "2/" .. target } }
				end,
				GetUnitDefID = function()
					return 1
				end,
				GetUnitTeam = function()
					return 1
				end,
				GetTeamList = function()
					return { 0, 1, 2, 3 }
				end,
				GetAIInfo = function(teamID)
					return 0, ({ "AI over MCP (2)", "BARb (1)", "AIoverMCP(1)" })[teamID]
				end,
				SetGameRulesParam = function(name, value)
					names[name] = value
				end,
			},
		})
		SpecEnv.include(env, "modules/mcp_bridge/gadgets/mcp_game_hooks.lua")
	end)

	it("sets how many missiles a unit keeps, with the presses that the game understands", function()
		GG.McpSetStockpileTarget(SILO, 137)
		assert.are.equal(137, target)
		assert.are.equal(1 + 1 + 1 + 2, presses)
		GG.McpSetStockpileTarget(SILO, 0)
		assert.are.equal(0, target)
	end)

	it("leaves units alone that keep none, or that have the number already", function()
		GG.McpSetStockpileTarget(TANK, 3)
		GG.McpSetStockpileTarget(SILO, 10)
		assert.are.equal(0, presses)
	end)

	it("names the AIs over MCP, and no other", function()
		gadget:GameID()
		assert.are.same({ ainame_1 = "AI over MCP", ainame_3 = "AI over MCP" }, names)
	end)
end)
