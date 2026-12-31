local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("MCP bridge kept state", function()
	local KeptState ---@type table
	local messages, params

	before_each(function()
		messages, params = {}, {}
		KeptState = SpecEnv.include(
			SpecEnv.new({
				Spring = {
					SendLuaRulesMsg = function(message)
						assert.is_true(#message < 65000)
						messages[#messages + 1] = message
					end,
					SetTeamRulesParam = function(teamID, name, value)
						params[teamID .. name] = value
					end,
					GetTeamRulesParam = function(teamID, name)
						return params[teamID .. name]
					end,
				},
			}),
			"modules/mcp_bridge/kept_state.lua"
		)
	end)

	local function mayKeep(teamID)
		return teamID == 1
	end

	it("puts a long text in place only once all of it has come", function()
		local text = ("a|b\n"):rep(20000)
		local receive = KeptState.NewReceiver()
		KeptState.Send(1, "state", "short")
		KeptState.Send(1, "state", text)
		assert.equal(4, #messages)
		for i, message in ipairs(messages) do
			assert.is_true(receive(message, mayKeep))
			assert.equal(i == 4 and text or "short", KeptState.Get(1, "state"))
		end
		KeptState.Send(1, "state", "")
		receive(messages[5], mayKeep)
		assert.is_nil(KeptState.Get(1, "state"))
	end)

	it("takes nothing for teams that the sender may not play, nor malformed messages", function()
		local receive = KeptState.NewReceiver()
		KeptState.Send(2, "state", "text")
		assert.is_true(receive(messages[1], mayKeep))
		for _, message in ipairs({
			"mcp_keep|",
			"mcp_keep|1|other|1|1|x",
			"mcp_keep|1|state|2|2|x",
			"mcp_keep|x|state|1|1|x",
		}) do
			assert.is_true(receive(message, mayKeep))
		end
		assert.same({}, params)
		assert.is_false(receive("mcp_order|1|10||5|1", mayKeep))
	end)
end)
