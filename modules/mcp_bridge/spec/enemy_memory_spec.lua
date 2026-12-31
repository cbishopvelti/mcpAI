local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MY_TEAM, ENEMY_TEAM = 0, 1
local MY_ALLY_TEAM = 10
local TURRET, TANK = 1, 2

describe("MCP bridge enemy memory", function()
	local EnemyMemory ---@type table
	local units ---@type table<integer, table>
	local isGroundSeen, asTeam, frame ---@type boolean, boolean, integer

	before_each(function()
		isGroundSeen, asTeam, frame = false, true, 300
		units = {
			[21] = { team = ENEMY_TEAM, def = TURRET, x = 100, z = 200, inLos = true },
			[22] = { team = ENEMY_TEAM, def = TANK, x = 300, z = 400, inLos = true },
		}
		local function get(unitID)
			local unit = units[unitID]
			return unit and (unit.inLos or not asTeam) and unit or nil
		end
		local env = SpecEnv.new({
			UnitDefs = { [TURRET] = { speed = 0 }, [TANK] = { speed = 80 } },
			Spring = {
				GetGameFrame = function()
					return frame
				end,
				GetUnitDefID = function(unitID)
					return get(unitID) and get(unitID).def
				end,
				GetUnitPosition = function(unitID)
					local unit = get(unitID)
					if unit then
						return unit.x, 50, unit.z
					end
				end,
				GetUnitTeam = function(unitID)
					return get(unitID) and get(unitID).team
				end,
				GetUnitIsDead = function()
					return false
				end,
				AreTeamsAllied = function(a, b)
					return a == b
				end,
				IsUnitInLos = function(unitID)
					return units[unitID].inLos
				end,
				IsPosInLos = function()
					return isGroundSeen
				end,
			},
		})
		EnemyMemory = SpecEnv.include(env, "modules/mcp_bridge/enemy_memory.lua")
		EnemyMemory.See(MY_TEAM, 21)
		EnemyMemory.See(MY_TEAM, 22)
	end)

	---@return integer[]
	local function unseen()
		asTeam = false
		EnemyMemory.Refresh(MY_TEAM, MY_ALLY_TEAM, frame)
		asTeam = true
		local ids = {}
		for i, memory in ipairs(EnemyMemory.GetUnseen(MY_TEAM)) do
			ids[i] = memory.unitID
		end
		return ids
	end

	it("lists a building once it is out of sight, with the time it was last seen", function()
		assert.same({}, unseen())
		frame = 600
		assert.same({}, unseen())
		units[21].inLos, units[22].inLos = false, false
		frame = 900
		assert.same({ 21 }, unseen())
		assert.equal(600, EnemyMemory.GetUnseen(MY_TEAM)[1].frame)
		assert.same({}, EnemyMemory.GetUnseen(ENEMY_TEAM))
	end)

	it("does not tell that a building was destroyed before the team sees its empty place", function()
		units[21] = nil
		assert.same({ 21 }, unseen())
		isGroundSeen = true
		assert.same({}, unseen())
	end)

	it("knows a building from another unit that got its ID", function()
		units[21] = { team = ENEMY_TEAM, def = TANK, x = 900, z = 900, inLos = true }
		assert.same({ 21 }, unseen())
		isGroundSeen = true
		assert.same({}, unseen())
	end)

	it("forgets a building that changed sides", function()
		units[21].team, isGroundSeen = MY_TEAM, true
		unseen()
		assert.is_nil(EnemyMemory.Get(MY_TEAM, 21))
	end)
end)
