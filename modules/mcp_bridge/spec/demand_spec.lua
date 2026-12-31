local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local TEAM = 0
local BUILDER, FACTORY, FUSION, TANK, RADAR = 1, 2, 3, 4, 5

describe("MCP demand", function()
	local demand ---@type table
	local units ---@type table<integer, table>

	before_each(function()
		units = {}
		local env = SpecEnv.new({
			CMD = { WAIT = 5 },
			UnitDefs = {
				[BUILDER] = { name = "armck", buildSpeed = 100 },
				[FACTORY] = { name = "armlab", buildSpeed = 200 },
				[FUSION] = { name = "armfus", buildSpeed = 0, metalCost = 4000, energyCost = 20000, buildTime = 10000 },
				[TANK] = { name = "armpw", buildSpeed = 0, metalCost = 50, energyCost = 900, buildTime = 1000 },
				[RADAR] = { name = "armrad", buildSpeed = 0 },
			},
			includes = {
				["modules/mcp_bridge/game_facts.lua"] = {
					GetPriority = function(unitID)
						return units[unitID].priority or "normal"
					end,
				},
			},
			Spring = {
				GetTeamUnits = function()
					return table.sortedKeys(units)
				end,
				GetUnitDefID = function(unitID)
					return units[unitID].def
				end,
				GetUnitIsBuilding = function(unitID)
					return units[unitID].site
				end,
				GetUnitIsBeingBuilt = function(unitID)
					return units[unitID].isSite or false
				end,
				GetFactoryCommands = function(unitID)
					return units[unitID].def == FACTORY and { { id = units[unitID].order } } or nil
				end,
				GetUnitCurrentCommand = function(unitID)
					return units[unitID].order
				end,
				GetUnitResources = function(unitID)
					return 0, 0, 0, units[unitID].uses or 0
				end,
			},
		})
		demand = SpecEnv.include(env, "modules/mcp_bridge/demand.lua")
	end)

	it("says what is built at which full cost, by whom, and what else uses energy", function()
		units = {
			{ def = BUILDER, site = 20 },
			{ def = BUILDER, site = 20 },
			{ def = BUILDER, site = 21, priority = "low" },
			{ def = FACTORY, site = 22, uses = 3 },
			{ def = RADAR, uses = 60 },
			{ def = RADAR, uses = 40 },
			{ def = TANK, uses = 0 },
			[20] = { def = FUSION, isSite = true },
			[21] = { def = FUSION, isSite = true },
			[22] = { def = TANK, isSite = true },
		}
		assert.same({
			{ builds = "armfus", metal = 80, energy = 400, builders = { 1, 2 } },
			{ builds = "armfus", priority = "low", metal = 40, energy = 200, builders = { 3 } },
			{ builds = "armpw", metal = 10, energy = 180, builders = { 4 } },
			{ runs = "armrad", count = 2, energy = 100 },
		}, demand.Describe(TEAM))
		assert.same({ armfus = 600, armpw = 180, armrad = 100 }, demand.GetNames(TEAM, "energy"))
		assert.same({ armfus = 120, armpw = 10 }, demand.GetNames(TEAM, "metal"))
	end)

	it("leaves out builders and factories that wait", function()
		units = {
			{ def = BUILDER, site = 20, order = 5 },
			{ def = FACTORY, site = 22, order = 5 },
			[20] = { def = FUSION, isSite = true },
			[22] = { def = TANK, isSite = true },
		}
		assert.is_nil(demand.Describe(TEAM))
		assert.is_nil(demand.GetNames(TEAM, "energy"))
	end)
end)
