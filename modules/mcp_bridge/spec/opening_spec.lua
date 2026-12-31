local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local COMMANDER, TANK = 1, 2

describe("MCP bridge opening", function()
	local unitDefs, map ---@type integer[], table?
	local opening ---@type table

	before_each(function()
		unitDefs = { [7] = COMMANDER, [8] = TANK }
		map = { wind_min = 2, wind_max = 14, metal_spots = { free = {}, enemy = { { 100, 100 } } } }
		opening = SpecEnv.include(
			SpecEnv.new({
				includes = {
					["modules/mcp_bridge/unit_kinds.lua"] = {
						NeedsOrders = function(unitDefID)
							return unitDefID == COMMANDER
						end,
					},
				},
				Spring = {
					GetTeamUnits = function()
						return { 7, 8 }
					end,
					GetUnitDefID = function(unitID)
						return unitDefs[unitID]
					end,
				},
			}),
			"modules/mcp_bridge/opening.lua"
		)
	end)

	local function describeOpening()
		return opening.Describe(0, {
			get_unit = function(_, params)
				return { unit_id = params.unit_id, name = "armcom", x = 100, z = 100, build_options = { "armmex" } }
			end,
			get_map = function()
				return map
			end,
		})
	end

	it("has the builders and what they can build, and the nearest free metal spots first", function()
		for i = 10, 1, -1 do
			table.insert(map.metal_spots.free, { 100 + i * 50, 100 })
		end
		local result = describeOpening()
		assert.same(
			{ { unit_id = 7, name = "armcom", x = 100, z = 100, build_options = { "armmex" } } },
			result.builders
		)
		assert.equal(8, #result.metal_spots)
		assert.same({ 150, 100 }, result.metal_spots[1])
		assert.same({ 500, 100 }, result.metal_spots[8])
		assert.equal(14, result.wind_max)
	end)

	it("does without the spots while they are not known", function()
		map = nil
		assert.is_nil(describeOpening().metal_spots)
	end)

	it("has nothing to say without a builder", function()
		unitDefs[7] = TANK
		assert.is_nil(describeOpening())
	end)
end)
