local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("MCP bridge snapshot", function()
	local Snapshot ---@type table

	before_each(function()
		Snapshot = SpecEnv.include(SpecEnv.new({}), "modules/mcp_bridge/snapshot.lua")
	end)

	it("brings tables back unchanged", function()
		local value = {
			[31999] = { x = 100.5, z = -20, isDone = false },
			list = { 1, "two;}|\n", true, {} },
			never = -math.huge,
			always = math.huge,
			[""] = "",
		}
		assert.same(value, Snapshot.Decode(Snapshot.Encode(value)))
	end)

	it("keeps one table one table", function()
		local place = { x = 1 }
		local result = Snapshot.Decode(Snapshot.Encode({ first = { place }, places = { place, {}, place } }))
		assert.equal(result.first[1], result.places[1])
		assert.equal(result.first[1], result.places[3])
		assert.are_not.equal(result.places[1], result.places[2])
	end)

	it("gives nothing for text that it cannot read", function()
		local text = Snapshot.Encode({ name = "tanks", { 1 } })
		for length = 0, #text - 1 do
			assert.is_nil(Snapshot.Decode(text:sub(1, length)))
		end
		assert.is_nil(Snapshot.Decode(nil))
		assert.is_nil(Snapshot.Decode("something else"))
	end)
end)
