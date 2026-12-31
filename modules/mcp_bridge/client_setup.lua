-- The settings that make an MCP client start the server in server/, ready to paste.

local SERVER_NAME = "beyond-all-reason"
local DEFAULT_PORT = 51235

local ClientSetup = {}

ClientSetup.ARCHIVE = "MCP AI for Beyond All Reason" -- the name in modinfo.lua

---@class McpClientSetup
---@field desktop string for the configuration file of Claude Desktop, and of other clients that take JSON
---@field code string a command for Claude Code

---@param code string
---@param role McpRole
---@param game string
---@return string message for the player to send in a chat
function ClientSetup.GetMessage(code, role, game)
	local task = role == "helper" and "to help me" or "and play as an AI"
	return ("Join my %s game with the code %s %s."):format(game, code, task)
end

---@param port integer
---@return McpClientSetup? setup nil for a packaged archive, which has no server
function ClientSetup.Get(port)
	local archive = VFS.GetArchivePath(ClientSetup.ARCHIVE)
	if not archive or not archive:lower():find("%.sdd[/\\]?$") then
		return nil
	end
	-- Windows takes forward slashes too, and they need no escapes.
	local server = archive:gsub("\\", "/"):gsub("/$", "") .. "/server"
	local hasOwnPort = port ~= DEFAULT_PORT
	local env = hasOwnPort and string.format(',\n      "env": { "BAR_MCP_PORT": "%d" }', port) or ""
	return {
		desktop = string.format(
			[[
{
  "mcpServers": {
    "%s": {
      "command": "uv",
      "args": ["run", "--directory", "%s", "bar-mcp", "--chats"]%s
    }
  }
}
]],
			SERVER_NAME,
			server,
			env
		),
		code = string.format(
			'claude mcp add %s%s -- uv run --directory "%s" bar-mcp',
			SERVER_NAME,
			hasOwnPort and string.format(" --env BAR_MCP_PORT=%d", port) or "",
			server
		),
	}
end

return ClientSetup
