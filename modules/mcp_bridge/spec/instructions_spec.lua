local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("the instructions for clients", function()
	local Instructions ---@type table
	local settings ---@type table<string, string>

	before_each(function()
		settings = {}
		local env = SpecEnv.new({
			Spring = {
				GetConfigString = function(name, default)
					return settings[name] or default
				end,
				SetConfigString = function(name, value)
					settings[name] = value:sub(1, 480) -- about what the engine keeps
				end,
			},
		})
		Instructions = SpecEnv.include(env, "modules/mcp_bridge/instructions.lua")
	end)

	it("differ for the player's helper and for AIs until the player changes them", function()
		assert.are.equal(Instructions.GetDefault("helper"), Instructions.Get("helper"))
		assert.are_not.equal(Instructions.Get("helper"), Instructions.Get("ai"))
		Instructions.Save("ai", "Rush.")
		assert.are.equal("Rush.", Instructions.Get("ai"))
		assert.are.equal(Instructions.GetDefault("helper"), Instructions.Get("helper"))
	end)

	it("survive settings and start scripts, whatever is in them", function()
		local text = 'Attack = {50%};\n[go] "now" # caf\195\169 // 100%25'
		Instructions.Save("helper", text)
		assert.is_nil(settings.MCPPlayerInstructions1:find("[^%w.,%%+]"))
		assert.are.equal(text, Instructions.Get("helper"))
	end)

	it("may be long, and leave nothing behind when they get shorter", function()
		local text = ("Build a wall. "):rep(200)
		Instructions.Save("ai", text)
		assert.are.equal(text, Instructions.Get("ai"))
		Instructions.Save("ai", "Rush.")
		assert.are.equal("Rush.", Instructions.Get("ai"))
	end)

	it("give one AI its own, and go back to the default when they are emptied", function()
		Instructions.Save("ai", "Rush.")
		assert.are.equal("Defend!", Instructions.Get("ai", Instructions.Encode("Defend!")))
		Instructions.Save("ai", "")
		assert.are.equal(Instructions.GetDefault("ai"), Instructions.Get("ai"))
	end)

	it("follow later versions of the default if the player kept it", function()
		Instructions.Save("ai", Instructions.GetDefault("ai"))
		assert.are.equal("", settings.MCPAiInstructions1)
	end)
end)
