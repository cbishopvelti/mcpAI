local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local FOLDER = "modules/mcp_bridge/zero_k/"

describe("the bridge in Zero-K", function()
	local env, included ---@type table, table<string, string>

	before_each(function()
		included = {}
		local setUp = VFS.Include(FOLDER .. "env.lua", {
			table = table,
			math = math,
			ipairs = ipairs,
			pairs = pairs,
			setmetatable = setmetatable,
			Script = { SetWatchProjectile = function() end },
			Spring = { Utilities = { json = "the game's JSON" } },
			VFS = {
				ZIP = "z",
				Include = function(path)
					included[#included + 1] = path
					return path == "LuaRules/Configs/customcmds.lua" and { RAW_MOVE = 31109 } or path
				end,
			},
		})
		env = { gadgetHandler = {} }
		setUp(env)
	end)

	it("gets Zero-K's version of what differs, and its own files for the rest", function()
		assert.are.equal(FOLDER .. "game_facts.lua", env.require("modules/mcp_bridge/game_facts"))
		assert.are.equal(FOLDER .. "guide.lua", env.require("modules/mcp_bridge/guide"))
		assert.are.equal("modules/mcp_bridge/groups.lua", env.require("modules/mcp_bridge/groups"))
	end)

	it("gets the names of commands both ways, and the helpers that the game lacks", function()
		assert.are.equal(31109, env.GameCMD.RAW_MOVE)
		assert.are.equal("RAW_MOVE", env.GameCMD[31109])
		assert.are.equal("the game's JSON", env.Json)
		assert.are.same({ "a", "b" }, env.table.sortedKeys({ b = 1, a = 2 }))
		assert.are.equal(5, env.math.clamp(9, 1, 5))
		assert.are.same({ x = 9, z = 0 }, env.math.getClosestPosition(8, 0, { { x = 0, z = 0 }, { x = 9, z = 0 } }))
		assert.are.equal(table.concat, env.table.concat)
	end)

	it("finds the attacker where Zero-K's gadget handler puts it", function()
		local gameFacts = SpecEnv.include(SpecEnv.new({}), FOLDER .. "game_facts.lua")
		assert.are.same({ 5082, 1 }, { gameFacts.ReadAttacker(5082, 577, 1, 99) })
	end)

	it("does not load twice in Beyond All Reason, which finds the files by itself", function()
		local bar = SpecEnv.new({})
		bar.VFS.FileExists = function(path)
			return path == "modules/module_handler.lua"
		end
		for _, path in ipairs({
			"LuaRules/Gadgets/mcp_zero_k_bridge.lua",
			"LuaRules/Gadgets/mcp_zero_k_hooks.lua",
			"LuaUI/Widgets/mcp_zero_k_listener.lua",
		}) do
			local file = assert(io.open("mcp_ai/" .. path))
			local chunk = assert(loadstring(file:read("*a"), path))
			file:close()
			assert.is_false(setfenv(chunk, bar)())
		end
	end)
end)
