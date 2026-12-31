local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local TEAM, ENEMY = 0, 1
local MEX, TANK = 1, 2

describe("MCP lost extractors", function()
	local lost, occupant, isClaimed, isRemembered, unfinished

	before_each(function()
		occupant, isClaimed, isRemembered, unfinished = nil, false, false, {}
		local env = SpecEnv.new({
			UnitDefs = { [MEX] = { isMex = true }, [TANK] = {} },
			includes = {
				["modules/mcp_bridge/game_facts.lua"] = {
					IsExtractor = function(unitDef)
						return unitDef.isMex == true
					end,
				},
				["modules/mcp_bridge/enemy_memory.lua"] = {
					GetUnseen = function()
						return {}
					end,
				},
				["modules/mcp_bridge/build_places.lua"] = {
					GetTeamBuildSites = function()
						return {}
					end,
					GetSpotOccupant = function()
						return occupant and 50
					end,
					FindClaim = function()
						return isClaimed and {} or nil
					end,
					IsRemembered = function()
						return isRemembered
					end,
				},
			},
			Spring = {
				GetUnitPosition = function(unitID)
					return unitID * 100, 0, 200
				end,
				GetUnitIsBeingBuilt = function(unitID)
					return unfinished[unitID] == true
				end,
				GetUnitTeam = function()
					return occupant
				end,
				AreTeamsAllied = function(a, b)
					return a == b
				end,
			},
		})
		lost = SpecEnv.include(env, "modules/mcp_bridge/lost_extractors.lua").new(TEAM)
	end)

	it("lists finished extractors, once each, the latest first", function()
		unfinished[3] = true
		for _, unitID in ipairs({ 1, 2, 1, 3 }) do
			lost:onLoss(unitID, MEX)
		end
		lost:onLoss(4, TANK)
		assert.same({ free = { { 100, 200 }, { 200, 200 } } }, lost:describe())
	end)

	it("tells of an enemy on the spot, seen or remembered", function()
		lost:onLoss(1, MEX)
		occupant = ENEMY
		assert.same({ enemy = { { 100, 200 } } }, lost:describe())
		occupant, isRemembered = nil, true
		assert.same({ enemy = { { 100, 200 } } }, lost:describe())
	end)

	it("leaves a spot out while a builder is to fill it, and forgets it once it is filled", function()
		lost:onLoss(1, MEX)
		isClaimed = true
		assert.same({}, lost:describe())
		isClaimed, occupant, unfinished[50] = false, TEAM, true
		assert.same({}, lost:describe())
		occupant = nil
		assert.same({ free = { { 100, 200 } } }, lost:describe())
		occupant, unfinished[50] = TEAM, nil
		assert.same({}, lost:describe())
		occupant = nil
		assert.same({}, lost:describe())
	end)
end)
