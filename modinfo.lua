-- The game's half of the MCP AI: an archive that the engine loads on top of Beyond All Reason or Zero-K. A start script asks for
-- it with `mutator0`, which the lobby add-on writes. It has no dependency on the game, so it fits any version of it.
return {
	name = "MCP AI for Beyond All Reason", -- as in modules/mcp_bridge/client_setup.lua
	shortName = "MCPAI",
	description = "Lets AIs such as Claude play over MCP",
	modtype = 0, -- hidden, so that no lobby offers it as a game of its own
	url = "https://github.com/cbishopvelti/mcpAI",
}
