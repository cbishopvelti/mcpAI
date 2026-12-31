local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local TANK, SCOUT, COMMANDER = 1, 2, 3

describe("MCP bridge losses", function()
	local watch ---@type McpLossWatch
	local units ---@type table<integer, { def: integer, x: number, health: number, group: string? }>
	local second ---@type integer

	before_each(function()
		units, second = {}, 0
		local env = SpecEnv.new({
			Game = { gameSpeed = 30 },
			UnitDefs = {
				[TANK] = { name = "tank", speed = 50, metalCost = 200 },
				[SCOUT] = { name = "scout", speed = 100, metalCost = 30 },
				[COMMANDER] = { name = "commander", speed = 40, metalCost = 2700 },
			},
			includes = {
				["modules/mcp_bridge/game_facts.lua"] = {
					IsCommander = function(unitDef)
						return unitDef.name == "commander"
					end,
				},
				["modules/mcp_bridge/unit_kinds.lua"] = {
					GetKind = function()
						return "combat"
					end,
					GetSurfaceRange = function()
						return 300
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
				GetUnitHealth = function(unitID)
					return units[unitID].health * 100, 100
				end,
				GetUnitPosition = function(unitID)
					return units[unitID].x, 0, 100
				end,
				GetUnitIsDead = function()
					return false
				end,
				GetUnitIsBeingBuilt = function()
					return false
				end,
			},
		})
		watch = SpecEnv.include(env, "modules/mcp_bridge/loss_watch.lua").new(0)
	end)

	local function add(count, def, x, group)
		for _ = 1, count do
			units[#units + 1] = { def = def, x = x, health = 1, group = group }
		end
	end

	---@param unitIDs integer[]
	local function kill(unitIDs)
		for _, unitID in ipairs(unitIDs) do
			units[unitID] = nil
			watch:onDestroyed(unitID)
		end
	end

	---@param seconds integer?
	---@return table[] events
	local function pass(seconds)
		local events = {}
		for _ = 1, seconds or 1 do
			second = second + 1
			table.append(
				events,
				watch:check(function(unitID)
					return units[unitID].group
				end, function(unitIDs)
					return { advantage = #unitIDs / 10, enemies = { corbull = 7 } }
				end, second * 30)
			)
		end
		return events
	end

	it("tells each time that a group has lost another quarter, by damage or by deaths", function()
		add(8, TANK, 100, "army")
		add(2, TANK, 100)
		assert.equal(0, #pass(2))
		for unitID = 1, 4 do
			units[unitID].health = 0.6
		end
		assert.equal(0, #pass()) -- a fifth
		kill({ 1 })
		assert.same({
			{
				event = "heavy_losses",
				group = "army",
				x = 100,
				z = 100,
				lost = 0.28,
				left = { tank = 7 },
				advantage = 0.7,
				enemies = { corbull = 7 },
			},
		}, pass())
		assert.equal(0, #pass(3))
		kill({ 5, 6 })
		assert.equal(0.53, pass()[1].lost)
	end)

	it("starts anew after a calm, and takes in what joins", function()
		add(8, TANK, 100, "army")
		pass()
		kill({ 1 })
		pass(32)
		kill({ 2 })
		assert.equal(0, #pass()) -- a quarter of the first army, but only a seventh of what was left
		add(4, TANK, 100, "army")
		pass()
		kill({ 3 })
		assert.equal(0, #pass())
		kill({ 4 })
		assert.equal(0.27, pass()[1].lost)
	end)

	it("takes units in no group for an army when they are together, and gives their IDs", function()
		add(4, TANK, 100)
		add(4, TANK, 5000)
		pass()
		kill({ 1 })
		local events = pass()
		assert.equal(1, #events)
		assert.same({ 2, 3, 4 }, events[1].unit_ids)
		assert.is_nil(events[1].group)
	end)

	it("leaves out small packs, commanders, and what was reclaimed or given away", function()
		add(5, SCOUT, 100, "scouts")
		add(4, TANK, 100, "army")
		add(1, COMMANDER, 100)
		pass()
		kill({ 1, 2, 3 })
		units[10].health = 0.2
		units[6], units[7] = nil, nil
		assert.equal(0, #pass())
	end)
end)
