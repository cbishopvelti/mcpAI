local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local SOLAR = 3

describe("MCP bridge order message", function()
	local OrderMessage ---@type table

	before_each(function()
		OrderMessage =
			SpecEnv.include(SpecEnv.new({ UnitDefs = { [SOLAR] = {} } }), "modules/mcp_bridge/order_message.lua")
	end)

	it("brings an order across unchanged", function()
		for _, order in ipairs({
			{ teamID = 1, unitIDs = { 5, 31999 }, commandID = 10, params = { 100.5, -20, 7 }, options = { "shift" } },
			{ teamID = 0, unitIDs = { 5 }, commandID = -SOLAR, params = {}, options = { "shift", "ctrl" } },
		}) do
			assert.same(order, OrderMessage.Decode(OrderMessage.Encode(order)))
		end
	end)

	it("reads nothing from other or malformed messages", function()
		for _, message in ipairs({
			"",
			"something else",
			"mcp_order|",
			"mcp_order|1|10||5",
			"mcp_order|x|10||5|1",
			"mcp_order|1|10||5|1|2",
			"mcp_order|1|10|super|5|1",
			"mcp_order|1|10||-5|1",
			"mcp_order|1|10|||1",
			"mcp_order|1|10||5|nan",
			"mcp_order|1|10||5|1e999",
			"mcp_order|1|10||5|abc",
			"mcp_order|1|-99||5|1",
		}) do
			assert.is_nil(OrderMessage.Decode(message), message)
		end
	end)
end)
