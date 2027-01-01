local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("MCP bridge sight map", function()
	local sightMap ---@type McpSightMap
	local seenTo, radarTo ---@type number, number how far east

	local function look(frame)
		for turn = 0, 4 do
			sightMap:look(frame + turn * 30)
		end
	end

	before_each(function()
		seenTo, radarTo = 0, 0
		local env = SpecEnv.new({
			Game = { gameSpeed = 30, mapSizeX = 4000, mapSizeZ = 4000 },
			Spring = {
				GetGroundHeight = function()
					return 0
				end,
				IsPosInLos = function(x)
					return x < seenTo
				end,
				IsPosInRadar = function(x)
					return x < radarTo
				end,
			},
		})
		sightMap = SpecEnv.include(env, "modules/mcp_bridge/sight_map.lua").new()
	end)

	it("knows nothing of a place that it never saw, and all of one in sight or on radar", function()
		look(0)
		assert.equal(0, sightMap:getShare(2000, 2000, 1000, 120))
		radarTo = 4000
		look(300)
		assert.equal(1, sightMap:getShare(2000, 2000, 1000, 420))
	end)

	it("counts the part that it saw, and less of it as time goes by", function()
		seenTo = 1900
		look(0)
		seenTo = 0
		assert.near(0.5, sightMap:getShare(2000, 2000, 1000, 120), 0.1)
		assert.near(0.25, sightMap:getShare(2000, 2000, 1000, 70 * 30), 0.06)
		assert.equal(0, sightMap:getShare(2000, 2000, 1000, 130 * 30))
	end)
end)
