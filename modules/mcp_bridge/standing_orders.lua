-- What a group does by itself between the client's calls. Runs in the gadget's unsynced half, once a second, as the
-- group's team.

return {
	KINDS = {
		retreat = require("modules/mcp_bridge/standing_orders/retreat"),
		withdraw = require("modules/mcp_bridge/standing_orders/withdraw"),
		evade = require("modules/mcp_bridge/standing_orders/evade"),
		defend = require("modules/mcp_bridge/standing_orders/defend"),
		attack_when_gathered = require("modules/mcp_bridge/standing_orders/attack"),
		rebuild = require("modules/mcp_bridge/standing_orders/rebuild"),
		claim_metal = require("modules/mcp_bridge/standing_orders/claim_metal"),
		scout = require("modules/mcp_bridge/standing_orders/scout"),
		avoid_guns = require("modules/mcp_bridge/standing_orders/avoid_guns"),
		balance_economy = require("modules/mcp_bridge/standing_orders/balance_economy"),
		reclaim = require("modules/mcp_bridge/standing_orders/reclaim"),
		stay_within = require("modules/mcp_bridge/standing_orders/stay_within"),
	}, ---@type table<string, McpStandingOrder>
	-- The first has first call on a unit.
	SEQUENCE = {
		"retreat",
		"evade",
		"withdraw",
		"defend",
		"attack_when_gathered",
		"scout",
		"avoid_guns",
		"stay_within",
		"balance_economy",
		"rebuild",
		"claim_metal",
		"reclaim",
	},
}
