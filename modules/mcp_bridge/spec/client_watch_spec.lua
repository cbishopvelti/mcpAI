local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local RED = 1
local CLAUDE = 51

describe("MCP bridge client watch", function()
	local watch ---@type McpClientWatch

	before_each(function()
		watch = SpecEnv.include(SpecEnv.new({}), "modules/mcp_bridge/client_watch.lua").new()
	end)

	---@return McpWarning?
	local function after(seconds, clientID)
		watch:advance(seconds, true)
		return watch:check(RED, clientID)
	end

	it("says nothing before the match has started", function()
		watch:advance(500, false)
		assert.is_nil(watch:check(RED, nil))
		assert.is_nil(after(1, nil))
	end)

	it("misses a chat for an AI some time after the start, or after the last one left", function()
		after(0, nil)
		assert.is_nil(after(19, nil))
		assert.equal("missing", after(1, nil))
		watch:add(CLAUDE)
		assert.is_nil(after(1, CLAUDE))
		assert.is_nil(after(500, nil))
		assert.equal("missing", after(20, nil))
	end)

	it("notices a chat that joined in the lobby and does not react to the start", function()
		watch:add(CLAUDE)
		watch:onActivity(CLAUDE, true)
		watch:onActivity(CLAUDE, false)
		watch:advance(60, false)
		after(0, CLAUDE)
		assert.is_nil(after(29, CLAUDE))
		assert.equal("silent", after(1, CLAUDE))
		watch:onActivity(CLAUDE, true)
		assert.is_nil(after(500, CLAUDE))
	end)

	it("notices a chat that stops during the match, but lets it think", function()
		after(0, CLAUDE)
		watch:add(CLAUDE)
		after(5, CLAUDE)
		watch:onActivity(CLAUDE, true)
		watch:onActivity(CLAUDE, false)
		assert.is_nil(after(89, CLAUDE))
		assert.equal("quiet", after(1, CLAUDE))
	end)

	it("gives a client that gets another team time to react", function()
		watch:add(CLAUDE)
		after(0, CLAUDE)
		after(300, CLAUDE)
		watch:onSeat(CLAUDE)
		assert.is_nil(after(29, CLAUDE))
		assert.equal("silent", after(1, CLAUDE))
	end)

	it("knows nothing of a client whose server does not tell", function()
		assert.is_nil(after(0, CLAUDE))
		assert.is_nil(after(500, CLAUDE))
	end)
end)
