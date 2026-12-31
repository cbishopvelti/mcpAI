local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local FACTORY, TANK, PLANE = 1, 2, 3
local TEAM = 0

describe("MCP bridge factory exits", function()
	local exits ---@type McpFactoryExits
	local inYard ---@type table<integer, { def: integer, isBeingBuilt: boolean? }>

	before_each(function()
		inYard = { [1] = { def = FACTORY } }
		local env = SpecEnv.new({
			Game = { gameSpeed = 30, squareSize = 8 },
			UnitDefs = {
				[FACTORY] = { isFactory = true, speed = 0, xsize = 12, zsize = 12 },
				[TANK] = { speed = 80 },
				[PLANE] = { speed = 200, canFly = true },
			},
			Spring = {
				GetTeamUnitsByDefs = function()
					return { 1 }
				end,
				GetUnitPosition = function()
					return 100, 0, 100
				end,
				GetUnitDefID = function(unitID)
					return inYard[unitID].def
				end,
				GetUnitIsBeingBuilt = function(unitID)
					return inYard[unitID].isBeingBuilt or false
				end,
				GetUnitsInCylinder = function()
					return table.sortedKeys(inYard)
				end,
			},
		})
		exits = SpecEnv.include(env, "modules/mcp_bridge/factory_exits.lua").new()
	end)

	---@return integer[] blockers reported during those seconds
	local function watch(firstSecond, lastSecond)
		local blockers = {}
		for second = firstSecond, lastSecond do
			for _, blocked in ipairs(exits:check(TEAM, second * 30)) do
				assert.equal(1, blocked.factoryID)
				blockers[#blockers + 1] = blocked.blockerID
			end
		end
		return blockers
	end

	it("reports a unit that stays in the yard, once", function()
		inYard[7] = { def = TANK }
		assert.same({}, watch(1, 10))
		assert.same({ 7 }, watch(11, 60))
	end)

	it("lets units pass that leave in time", function()
		for unitID = 11, 15 do
			inYard = { [1] = { def = FACTORY }, [unitID] = { def = TANK } }
			assert.same({}, watch(unitID * 8, unitID * 8 + 7))
		end
	end)

	it("ignores aircraft, and the unit under construction", function()
		inYard[7] = { def = PLANE }
		inYard[8] = { def = TANK, isBeingBuilt = true }
		assert.same({}, watch(1, 60))
	end)
end)
