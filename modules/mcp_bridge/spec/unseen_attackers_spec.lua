local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("MCP unseen attackers", function()
	local positions, unseen

	before_each(function()
		positions = { [1] = { 1000, 1000 } }
		unseen = SpecEnv.include(
			SpecEnv.new({
				WeaponDefs = { { type = "Cannon" }, { type = "Melee" } },
				Spring = {
					GetUnitPosition = function(unitID)
						local position = positions[unitID]
						if position then
							return position[1], 0, position[2]
						end
					end,
					GetGroundHeight = function()
						return 0
					end,
					-- the team sees 400 elmos around the unit, and further in the south
					IsPosInLos = function(x, _, z)
						return (x - 1000) ^ 2 + (z - 1000) ^ 2 < 400 ^ 2 or z > 1200
					end,
				},
			}),
			"modules/mcp_bridge/unseen_attackers.lua"
		)
	end)

	it("tells one of eight directions, and how far the team sees that way", function()
		local cases = {
			{ 2000, 1100, "E", 400 },
			{ 1000, 200, "N", 400 },
			{ 1800, 300, "NE", 400 },
			{ 200, 1010, "W", 400 },
			{ 1100, 3000, "S", 6000 },
		}
		for _, case in ipairs(cases) do
			positions[2] = { case[1], case[2] }
			local sector = unseen.GetSector(1, 2)
			assert.same({ direction = case[3], min_range = case[4] }, unseen.Describe(1, sector, 0))
		end
	end)

	it("tells what the shot looks like, where it has a name for that", function()
		positions[2] = { 2000, 1000 }
		local sector = unseen.GetSector(1, 2)
		assert.equal("plasma", unseen.Describe(1, sector, 0, 1).weapon)
		assert.is_nil(unseen.Describe(1, sector, 0, 2).weapon)
		assert.is_nil(unseen.Describe(1, sector, 0, -5).weapon)
	end)

	it("tells nothing of an attacker that is gone", function()
		assert.is_nil(unseen.GetSector(1, 2))
	end)
end)
