local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("the settings for MCP clients", function()
	local function get(archive, port)
		local env = SpecEnv.new({})
		env.VFS.GetArchivePath = function()
			return archive
		end
		return SpecEnv.include(env, "modules/mcp_bridge/client_setup.lua").Get(port or 51235)
	end

	it("start the server of this very archive", function()
		local setup = get("C:\\Games\\My BAR\\games\\mcpAI.sdd")
		local server = Json.decode(setup.desktop).mcpServers["beyond-all-reason"]
		local folder = "C:/Games/My BAR/games/mcpAI.sdd/server"
		assert.are.same({ command = "uv", args = { "run", "--directory", folder, "bar-mcp", "--chats" } }, server)
		assert.are.equal(
			'claude mcp add beyond-all-reason -- uv run --directory "' .. folder .. '" bar-mcp',
			setup.code
		)
	end)

	it("come with the message that gives a chat its code", function()
		local ClientSetup = SpecEnv.include(SpecEnv.new({}), "modules/mcp_bridge/client_setup.lua")
		assert.is_truthy(
			ClientSetup.GetMessage("4827", "helper", "Zero-K")
				:find("my Zero-K game with the code 4827 to help me", 1, true)
		)
		assert.is_truthy(
			ClientSetup.GetMessage("4827", "ai", "Zero-K"):find("with the code 4827 and play as an AI", 1, true)
		)
	end)

	it("name the port only if it is not the usual one", function()
		local setup = get("/bar/games/mcpAI.sdd", 5000)
		assert.are.same({ BAR_MCP_PORT = "5000" }, Json.decode(setup.desktop).mcpServers["beyond-all-reason"].env)
		assert.is_truthy(setup.code:find("--env BAR_MCP_PORT=5000 --", 1, true))
	end)

	it("do not exist for a packaged archive", function()
		assert.is_nil(get("/bar/packages/0a1b.sdp"))
		assert.is_nil(get(nil))
	end)
end)
