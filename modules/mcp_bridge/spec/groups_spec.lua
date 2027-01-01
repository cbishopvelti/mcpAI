local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MY_TEAM, ENEMY_TEAM, GAIA = 0, 1, 2
local BUILDER, FACTORY, TANK, MEX, MOHO, SOLAR, NANO, PLANE, CANNON, TURRET = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10
local MOVE, FIGHT, ATTACK, RECLAIM = 10, 16, 20, 90
local MAX_UNITS = 32000
local KILLED, RECLAIMED, KILLED_BY_LUA = -5, -12, -6
local HOME = { x = 100, z = 100 }

describe("MCP bridge groups", function()
	local OrderMessage ---@type table
	local groups ---@type McpGroups
	local units ---@type table<integer, { team: integer, def: integer, x: number, z: number, health: number, order: Command?, unfinished: boolean? }>
	local events ---@type table[]
	local given ---@type McpOrder[]
	local frame ---@type integer
	local isBlocked ---@type boolean
	local remembered ---@type McpMemory[]
	local returned ---@type table<string, integer[]>
	local spots ---@type { isMetalMap: boolean, metal: McpSpot[] }
	local features ---@type table<integer, { x: number, z: number, metal: number }>
	local resources ---@type table<string, number[]> current, storage, pull and income
	local front ---@type { x: number, z: number }?
	local advantage ---@type number?
	local isInSight ---@type fun(x: number, z: number): boolean

	local function addUnit(unitID, def, x, z, team)
		units[unitID] = { team = team or MY_TEAM, def = def, x = x, z = z, health = 1 }
	end

	---A second passes: the groups act, and the units take their orders.
	---@return McpOrder[] given what was ordered meanwhile
	local function tick(seconds)
		given = {}
		for _ = 1, seconds or 1 do
			frame = frame + 30
			groups:tick()
		end
		return given
	end

	local function arrive()
		for _, unit in pairs(units) do
			if unit.order then
				unit.x, unit.z, unit.order = unit.order.params[1], unit.order.params[3], nil
			end
		end
	end

	local function set(params)
		local result, err = groups:set(params)
		assert(result, err)
		return result
	end

	local function getUnitIDs(name)
		local unitIDs = {}
		for _, ids in pairs(groups:list({ group = name }).groups[1].units) do
			table.append(unitIDs, ids)
		end
		return unitIDs
	end

	local function eventNames()
		local names = {}
		for i, event in ipairs(events) do
			names[i] = event.event .. ":" .. (event.order or event.group)
		end
		return names
	end

	---@type table<integer, number> builders that get to nothing east of there
	local cutOffFrom
	local function canBuildAt(unitID, x)
		return x < (cutOffFrom[unitID] or math.huge)
	end

	before_each(function()
		cutOffFrom = {}
		events, given, frame, isBlocked = {}, {}, 3000, false
		units, remembered, returned = {}, {}, {}
		front, advantage = nil, nil
		spots = { isMetalMap = false, metal = {} }
		features = {}
		resources = { metal = { 100, 1000, 10, 10 }, energy = { 1000, 1000, 10, 10 } }
		isInSight = function()
			return false
		end
		local env
		env = SpecEnv.new({
			CMD = { MOVE = MOVE, FIGHT = FIGHT, ATTACK = ATTACK, AREA_ATTACK = 21, MANUALFIRE = 105, RECLAIM = RECLAIM },
			Game = {
				gameSpeed = 30,
				mapSizeX = 4096,
				mapSizeZ = 4096,
				extractorRadius = 80,
				maxUnits = MAX_UNITS,
				envDamageTypes = { Killed = KILLED, Reclaimed = RECLAIMED, KilledByLua = KILLED_BY_LUA },
			},
			UnitDefs = {
				[BUILDER] = {
					name = "armck",
					speed = 30,
					buildOptions = { MEX, SOLAR, NANO, TURRET },
					canReclaim = true,
				},
				[FACTORY] = { name = "armlab", isFactory = true, buildOptions = { TANK } },
				[TANK] = { name = "armstump", speed = 60, maxWeaponRange = 350, metalCost = 200 },
				[MEX] = { name = "armmex", extractsMetal = 0.001 },
				[MOHO] = { name = "armmoho", extractsMetal = 0.004 },
				[SOLAR] = { name = "armsolar", energyMake = 0, energyUpkeep = -20, buildSpeed = 0 },
				[NANO] = {
					name = "armnanotc",
					energyMake = 0,
					energyUpkeep = 0,
					windGenerator = 0,
					tidalGenerator = 0,
					buildSpeed = 200,
				},
				[PLANE] = { name = "armpeep", speed = 300, canFly = true },
				[CANNON] = { name = "cortoast", maxWeaponRange = 1300 },
				[TURRET] = { name = "corllt", maxWeaponRange = 430 },
			},
			UnitDefNames = {
				armmex = { id = MEX },
				armstump = { id = TANK },
				armsolar = { id = SOLAR },
				armnanotc = { id = NANO },
				corllt = { id = TURRET },
			},
			Script = {
				LuaUI = {
					McpGetSpots = function()
						return spots
					end,
				},
			},
			includes = {
				["modules/mcp_bridge/queries.lua"] = {
					find_build_position = function(_, params)
						return { x = params.x, z = params.z, facing = 0 }
					end,
				},
				["modules/mcp_bridge/enemy_memory.lua"] = {
					GetUnseen = function()
						return remembered
					end,
					GetAll = function()
						return remembered
					end,
					Get = function(_, unitID)
						return table.filterArray(remembered, function(memory)
							return memory.unitID == unitID
						end)[1]
					end,
				},
				["modules/mcp_bridge/order_names.lua"] = {
					GetCurrent = function(unitID)
						local order = units[unitID].order
						return order and ({ [MOVE] = "move", [FIGHT] = "fight" })[order.id] or nil
					end,
				},
				-- has a spec of its own
				["modules/mcp_bridge/standing_orders/evade.lua"] = {
					read = function()
						return {}
					end,
					start = function(troops)
						for _, member in ipairs(troops.members) do
							member.evade = { sinceFrame = 0 }
						end
					end,
					tick = function() end,
					describe = function()
						return {}
					end,
					isStandingBy = function(member)
						return member.evade ~= nil
					end,
				},
				["modules/mcp_bridge/build_sites.lua"] = { Remember = function() end },
				["modules/mcp_bridge/reach.lua"] = {
					GetNearestPlace = function(unitID, places)
						local near = table.filterArray(places, function(place)
							return canBuildAt(unitID, place.x)
						end)
						return near[1] and math.getClosestPosition(units[unitID].x, units[unitID].z, near) or nil
					end,
					GetNearestUnit = function(unitIDs, x, z)
						local able = table.filterArray(unitIDs, function(unitID)
							return canBuildAt(unitID, x)
						end)
						local nearest = math.getClosestPosition(
							x,
							z,
							table.map(able, function(unitID)
								return { x = units[unitID].x, z = units[unitID].z, unitID = unitID }
							end)
						)
						return nearest and nearest.unitID
					end,
				},
				["modules/mcp_bridge/unit_kinds.lua"] = {
					GetKind = function(unitDefID)
						return ({ "builder", "factory", "combat", "economy", "economy" })[unitDefID]
					end,
					GetSurfaceRange = function(unitDef)
						return unitDef.maxWeaponRange or 0
					end,
				},
			},
			Spring = {
				GetGameFrame = function()
					return frame
				end,
				GetGaiaTeamID = function()
					return GAIA
				end,
				AreTeamsAllied = function(a, b)
					return a == b
				end,
				GetUnitTeam = function(unitID)
					return units[unitID] and units[unitID].team
				end,
				GetUnitDefID = function(unitID)
					return units[unitID].def
				end,
				GetUnitIsDead = function(unitID)
					return units[unitID] == nil
				end,
				GetUnitIsBeingBuilt = function(unitID)
					return units[unitID].unfinished == true
				end,
				GetUnitHealth = function(unitID)
					return units[unitID].health * 500, 500
				end,
				GetUnitPosition = function(unitID)
					return units[unitID].x, 0, units[unitID].z
				end,
				GetUnitBuildFacing = function()
					return 0
				end,
				GetUnitCommands = function(unitID)
					return { units[unitID].order }
				end,
				GetUnitCurrentCommand = function(unitID, index)
					local order = units[unitID].order
					if order and (index or 1) == 1 then
						return order.id, 0, 1, unpack(order.params)
					end
				end,
				GetTeamResources = function(_, resource)
					return unpack(resources[resource])
				end,
				IsPosInLos = function(x, _, z)
					return isInSight(x, z)
				end,
				GetFeaturesInCylinder = function(x, z, radius)
					local found = {}
					for featureID, feature in pairs(features) do
						if math.distance2dSquared(x, z, feature.x, feature.z) <= radius * radius then
							found[#found + 1] = featureID
						end
					end
					return found
				end,
				GetFeatureResources = function(featureID)
					return features[featureID].metal
				end,
				GetFeaturePosition = function(featureID)
					return features[featureID].x, 0, features[featureID].z
				end,
				ValidFeatureID = function(featureID)
					return features[featureID] ~= nil
				end,
				GetUnitsInCylinder = function(x, z, radius, teamID)
					local found = {}
					for unitID, unit in pairs(units) do
						if
							math.distance2dSquared(x, z, unit.x, unit.z) <= radius * radius
							and (not teamID or unit.team == teamID)
						then
							found[#found + 1] = unitID
						end
					end
					return found
				end,
				GetGroundHeight = function()
					return 0
				end,
				GetTeamStartPosition = function()
					return 100, 0, 1000
				end,
				Pos2BuildPos = function(_, x, y, z)
					return x, y, z
				end,
				TestBuildOrder = function()
					return isBlocked and 0 or 2
				end,
				SendLuaRulesMsg = function(message)
					local order = OrderMessage.Decode(message)
					given[#given + 1] = order
					for _, unitID in ipairs(order.unitIDs) do
						if order.options[1] ~= "shift" then
							units[unitID].order = { id = order.commandID, params = order.params, options = {} }
						end
					end
				end,
			},
		})
		OrderMessage = SpecEnv.include(env, "modules/mcp_bridge/order_message.lua")
		groups = SpecEnv.include(env, "modules/mcp_bridge/groups.lua").new(MY_TEAM)
		groups:connect({
			isIdle = function(unitID)
				return units[unitID].order == nil
			end,
			record = function(event)
				events[#events + 1] = event
			end,
			enemies = {
				getLast = function() end,
			},
			findFront = function()
				if front then
					return front.x, front.z
				end
			end,
			assess = function()
				return { advantage = advantage, enemies = { corbull = 7 } }
			end,
			onReturned = function(group, unitIDs)
				returned[group] = unitIDs
			end,
		})
	end)

	describe("membership", function()
		before_each(function()
			addUnit(11, TANK, 100, 100)
			addUnit(12, TANK, 100, 100)
			addUnit(21, TANK, 100, 100, ENEMY_TEAM)
			addUnit(31, FACTORY, 200, 200)
		end)

		it("tells how far a group is strung out", function()
			for i = 1, 5 do
				addUnit(40 + i, TANK, 1000 + (i == 5 and 1000 or 0), 500)
			end
			set({ group = "column", add = { 41, 42, 43, 44, 45 } })
			local column = groups:list({ group = "column" }).groups[1]
			assert.same({ 1200, 200, 800 }, { column.x, column.spread, column.farthest })
			set({ group = "column", remove = { 42, 43, 44, 45 } })
			assert.is_nil(groups:list({ group = "column" }).groups[1].spread)
		end)

		it("holds a unit in one group at most, and tells which IDs it skipped", function()
			local army = set({ group = "army", add = { 11, 12, 21, 99 } })
			assert.same({ 11, 12 }, getUnitIDs("army"))
			assert.same({ 21, 99 }, army.skipped)
			assert.same({ armstump = 2 }, army.units)
			set({ group = "raid", add = { 12 } })
			assert.same({ 11 }, getUnitIDs("army"))
			assert.same({ 12 }, getUnitIDs("raid"))
			set({ group = "army", disband = true })
			assert.equal(1, #groups:list({}).groups)
		end)

		it("takes in what its factories make, of the kind it wants", function()
			set({ group = "army", join_from = { 31 } })
			addUnit(13, TANK, 200, 200)
			addUnit(14, BUILDER, 200, 200)
			addUnit(15, TANK, 200, 200)
			groups:onProduced(13, TANK, 31)
			groups:onProduced(14, BUILDER, 31)
			groups:onProduced(15, TANK, 32)
			assert.same({ 13 }, getUnitIDs("army"))
			set({ group = "army", join_from = {}, remove = { 13 } })
			assert.same({}, getUnitIDs("army"))
		end)

		it("tells once that a group has lost all its units, and keeps its standing orders", function()
			set({ group = "army", add = { 11 }, retreat = HOME })
			units[11] = nil
			tick(3)
			assert.same({ "group_empty:army" }, eventNames())
			local army = set({ group = "army", add = { 12 } })
			assert.equal(100, army.standing_orders.retreat.x)
			units[12] = nil
			tick()
			assert.equal(2, #events)
		end)

		it("sums up how a group is doing", function()
			set({ group = "army", add = { 11, 12 } })
			units[11].order, units[11].health = { id = FIGHT, params = {} }, 0.5
			units[12].x, units[12].z = 300, 200
			local army = groups:list({}).groups[1]
			assert.same({ fight = 1, none = 1 }, army.orders)
			assert.near(0.75, army.health, 1e-5)
			assert.equal(200, army.x)
			assert.equal(150, army.z)
			assert.is_nil(groups:list({ group = "navy" }))
		end)

		it("changes nothing when part of the call is wrong", function()
			set({ group = "army", add = { 11 } })
			for _, params in ipairs({
				{ group = "" },
				{ group = "new" },
				{ group = "new", add = { 99 } },
				{ group = "gone", disband = true },
				{ group = "army", add = { 12 }, join_from = { 12 } },
				{ group = "army", add = { 12 }, join_kind = "all" },
				{ group = "army", add = { 12 }, cancel = { "fight" } },
				{ group = "army", add = { 12 }, retreat = { x = 1 } },
				{ group = "army", add = { 12 }, retreat = { x = 1, z = 9999 } },
				{ group = "army", add = { 12 }, retreat = { x = 1, z = 1, below = 0.95 } },
				{ group = "army", add = { 12 }, attack_when_gathered = { x = 1, z = 1, target_x = 1, target_z = 1 } },
				{ group = "army", add = { 12 }, rebuild = { unit_ids = { 11 } } },
				{ group = "army", add = { 12 }, rebuild = { unit_ids = { 99 } } },
			}) do
				local result, err = groups:set(params)
				assert.is_nil(result)
				assert.is_string(err)
			end
			assert.same({ 11 }, getUnitIDs("army"))
			assert.equal(1, #groups:list({}).groups)
		end)
	end)

	describe("retreat", function()
		before_each(function()
			for unitID = 11, 13 do
				addUnit(unitID, TANK, 2000, 2000 + unitID)
			end
			set({ group = "army", add = { 11, 12, 13 }, retreat = { x = 100, z = 100, below = 0.4, ["until"] = 0.8 } })
		end)

		it("sends off who is hurt, and back to the others once recovered", function()
			assert.same({}, tick())
			units[12].health = 0.39
			local orders = tick()
			assert.equal(1, #orders)
			assert.same({ 12 }, orders[1].unitIDs)
			assert.equal(MOVE, orders[1].commandID)
			assert.same({ 100, 0, 100 }, orders[1].params)
			assert.same({ "standing_order_fired:retreat" }, eventNames())
			assert.same({ 12 }, groups:list({}).groups[1].standing_orders.retreat.retreating)
			assert.is_true(groups:isStandingBy(12))
			assert.is_false(groups:isStandingBy(11))

			arrive()
			units[12].health = 0.7
			assert.same({}, tick(20))
			units[12].health = 0.8
			orders = tick()
			assert.same({ 12 }, orders[1].unitIDs)
			assert.equal(FIGHT, orders[1].commandID)
			assert.near(2000, orders[1].params[1], 1e-3)
			assert.equal(1, #events)
		end)

		it("sends a unit again that has stopped on the way", function()
			units[12].health = 0.1
			tick()
			units[12].order = nil
			assert.same({}, tick(9))
			assert.same({ 12 }, tick()[1].unitIDs)
		end)

		it("goes on after a direct order", function()
			units[12].health = 0.1
			tick()
			assert.same({}, groups:onDirectOrder({ 12 }, false))
			units[12].order = { id = MOVE, params = { 900, 0, 900 }, options = {} }
			assert.same({}, tick(20))
			arrive()
			assert.same({}, tick(5))
			assert.same({ 12 }, tick()[1].unitIDs)
			units[12].health = 0.9
			tick()
			assert.same({}, groups:list({}).groups[1].standing_orders.retreat.retreating)
		end)

		it("keeps those who retreat out of orders to the group", function()
			units[12].health = 0.1
			tick()
			local unitIDs, retreating = groups:getOrderable("army")
			assert.same({ 11, 13 }, unitIDs)
			assert.equal(1, retreating)
			units[11].health, units[13].health = 0.1, 0.1
			tick()
			assert.is_nil(groups:getOrderable("army"))
			assert.is_nil(groups:getOrderable("navy"))
			set({ group = "army", cancel = { "retreat" } })
			assert.equal(3, #groups:getOrderable("army"))
		end)
	end)

	describe("attack when gathered", function()
		local attack ---@type table

		before_each(function()
			attack = { count = 3, x = 1000, z = 1000, target_x = 3000, target_z = 3000 }
			addUnit(31, FACTORY, 200, 200)
			for unitID = 11, 14 do
				addUnit(unitID, TANK, 200, 200)
			end
		end)

		it("gathers, attacks once with everyone, and ends", function()
			set({ group = "army", add = { 11, 12, 13, 14 }, attack_when_gathered = attack })
			local orders = tick()
			assert.same({ 11, 12, 13, 14 }, orders[1].unitIDs)
			assert.equal(MOVE, orders[1].commandID)
			assert.same({}, tick(3))
			for unitID = 11, 12 do
				units[unitID].x, units[unitID].z, units[unitID].order = 1000, 1100, nil
			end
			assert.same({}, tick())
			local state = groups:list({}).groups[1].standing_orders.attack_when_gathered
			assert.equal(2, state.gathered)
			assert.equal(2, state.on_the_way)
			assert.is_true(groups:isStandingBy(11))

			units[13].x, units[13].z = 1000, 900
			orders = tick()
			assert.equal(1, #orders)
			table.sort(orders[1].unitIDs)
			assert.same({ 11, 12, 13, 14 }, orders[1].unitIDs)
			assert.equal(FIGHT, orders[1].commandID)
			assert.same({ 3000, 0, 3000 }, orders[1].params)
			local march = groups:getMarches()[1]
			assert.same({ 11, 12, 13, 14 }, march.unitIDs)
			assert.is_nil(march.errand.isCommitted)
			assert.equal("standing_order_ended", events[#events].event)
			assert.is_nil(groups:list({}).groups[1].standing_orders.attack_when_gathered)
			assert.same({}, tick(20))
		end)

		it("goes through with it, and each at its own speed, when told so", function()
			local order = table.merge(attack, { together = false, commit = true, count = 1 })
			set({ group = "army", add = { 11, 12 }, attack_when_gathered = order })
			tick()
			arrive()
			tick()
			assert.equal(FIGHT, units[11].order.id)
			assert.same({}, groups:getMarches())
			assert.is_true(groups:standsFast(11))
			order.commit = "yes"
			assert.matches("commit must be", select(2, groups:set({ group = "army", attack_when_gathered = order })))
		end)

		it("sends wave after wave when it repeats", function()
			attack["repeat"] = true
			set({ group = "army", add = { 11, 12, 13 }, join_from = { 31 }, attack_when_gathered = attack })
			tick()
			arrive()
			assert.equal(FIGHT, tick()[1].commandID)
			groups:onProduced(14, TANK, 31)
			local orders = tick()
			assert.equal(1, #orders)
			assert.same({ 14 }, orders[1].unitIDs)
			assert.equal(MOVE, orders[1].commandID)
			for unitID = 15, 16 do
				addUnit(unitID, TANK, 200, 200)
				groups:onProduced(unitID, TANK, 31)
			end
			tick()
			arrive()
			orders = tick()
			assert.same({ 14, 15, 16 }, orders[1].unitIDs)
			assert.equal(FIGHT, orders[1].commandID)
			assert.is_nil(table.concat(eventNames(), " "):find("ended"))
		end)

		it("counts on a unit again after its direct order, or at once when it is added", function()
			set({ group = "army", add = { 11, 12, 13 }, attack_when_gathered = attack })
			tick()
			assert.same({ "army" }, groups:onDirectOrder({ 13 }, false))
			arrive()
			units[13].order = { id = MOVE, params = { 3000, 0, 900 }, options = {} }
			assert.same({}, tick(20))
			assert.equal(1, groups:list({}).groups[1].on_direct_orders)
			assert.same({ 13 }, groups:list({ group = "army" }).groups[1].on_direct_orders)
			arrive()
			assert.same({}, tick(5))
			assert.is_true(groups:isStandingBy(13))
			assert.same({ 13 }, tick()[1].unitIDs)
			assert.is_nil(groups:list({}).groups[1].on_direct_orders)
			groups:onDirectOrder({ 13 }, false)
			set({ group = "army", add = { 13 } })
			assert.same({ 13 }, tick()[1].unitIDs)
			arrive()
			assert.equal(FIGHT, tick()[1].commandID)
		end)

		it("does not call back those who attack after a direct order", function()
			attack["repeat"] = true
			set({ group = "army", add = { 11, 12, 13 }, attack_when_gathered = attack })
			tick()
			arrive()
			assert.equal(FIGHT, tick()[1].commandID)
			assert.same({}, groups:onDirectOrder({ 11 }, false))
			arrive()
			assert.same({}, tick(20))
		end)

		it("gathers those who come back from a retreat", function()
			attack["repeat"] = true
			set({ group = "army", add = { 11, 12, 13 }, attack_when_gathered = attack, retreat = HOME })
			tick()
			arrive()
			tick()
			units[11].health = 0.2
			tick()
			arrive()
			units[11].health = 1
			local orders = tick()
			assert.equal(1, #orders)
			assert.same({ 11 }, orders[1].unitIDs)
			assert.same({ 1000, 0, 1000 }, orders[1].params)
		end)
	end)

	describe("rebuild", function()
		local function destroy(unitID, damageID)
			groups:onDestroyed(unitID, damageID)
			units[unitID] = nil
		end

		local function getState()
			return groups:list({}).groups[1].standing_orders.rebuild
		end

		---@return string? problem why the first missing building is not being rebuilt
		local function getProblem()
			return getState().missing[1].waiting_for
		end

		before_each(function()
			addUnit(11, BUILDER, 200, 200)
			addUnit(12, BUILDER, 900, 1000)
			addUnit(13, TANK, 1000, 1000)
			addUnit(41, MEX, 1000, 1000)
			addUnit(42, MEX, 1500, 1500)
			set({ group = "crew", add = { 11, 12, 13 }, rebuild = { unit_ids = { 41, 42 } } })
		end)

		it("has the nearest free builder replace what was destroyed, each time", function()
			assert.same({}, tick())
			for round = 1, 2 do
				destroy(41, KILLED)
				local orders = tick()
				assert.equal(1, #orders)
				assert.same({ 12 }, orders[1].unitIDs)
				assert.equal(-MEX, orders[1].commandID)
				assert.same({ 1000, 0, 1000, 0 }, orders[1].params)
				assert.equal(1, #getState().missing)
				assert.is_nil(getProblem())
				assert.same({}, tick(20))
				assert.equal(round, #events)
				addUnit(41, MEX, 1000, 1000)
				units[12].order = nil
				tick()
				assert.same({ buildings = 2, missing = {} }, getState())
			end
		end)

		it("starts over when the new building falls at once", function()
			units[11] = nil
			destroy(41, KILLED)
			tick(5)
			addUnit(41, MEX, 1000, 1000)
			units[41].unfinished = true
			tick()
			units[41].unfinished, units[12].order = nil, nil
			destroy(41, KILLED)
			assert.equal(1, #tick())
			assert.equal(2, #events)
		end)

		it("leaves busy builders to their work", function()
			units[11].order, units[12].order = { id = MOVE, params = {} }, { id = MOVE, params = {} }
			destroy(41, KILLED)
			assert.same({}, tick())
			assert.is_truthy(getProblem():find("free builder"))
			units[11].order = nil
			assert.same({ 11 }, tick()[1].unitIDs)
		end)

		it("does not fight over a builder that was ordered elsewhere", function()
			units[11].order = { id = MOVE, params = {} }
			destroy(41, KILLED)
			tick()
			units[12].order = { id = MOVE, params = {} }
			assert.same({}, tick(20))
			units[12].order = nil
			assert.equal(1, #tick())
		end)

		it("pauses after a builder gives up", function()
			units[11] = nil
			destroy(41, KILLED)
			tick()
			units[12].order = nil
			assert.same({}, tick(25))
			assert.is_truthy(getProblem():find("another try"))
			assert.equal(1, #tick(20))
			assert.equal(1, #events)
		end)

		it("waits for armed enemies in sight to leave, and for a free place", function()
			destroy(41, KILLED)
			addUnit(21, TANK, 1200, 1000, ENEMY_TEAM)
			assert.same({}, tick())
			assert.is_truthy(getProblem():find("enemies"))
			units[21] = nil
			remembered = { { unitID = 22, defID = TANK, x = 1300, z = 1000, frame = 0 } }
			assert.same({}, tick())
			assert.is_truthy(getProblem():find("enemies"))
			remembered[1].x, isBlocked = 1400, true
			assert.same({}, tick())
			assert.is_truthy(getProblem():find("free"))
			isBlocked = false
			assert.equal(1, #tick())
		end)

		it("finishes what somebody else began there", function()
			destroy(41, KILLED)
			addUnit(43, MEX, 1000, 1000)
			units[43].unfinished = true
			isBlocked = true
			assert.equal(1, #tick())
		end)

		it("gives up a building that was removed on purpose, and ends with the last", function()
			destroy(41, RECLAIMED)
			assert.same({}, tick())
			assert.same({ buildings = 1, missing = {} }, getState())
			destroy(42, RECLAIMED)
			assert.same({ "standing_order_ended:rebuild" }, eventNames())
		end)

		it("goes on with the upgrade of a building", function()
			addUnit(51, MOHO, 1000, 1000)
			destroy(41, KILLED_BY_LUA)
			tick()
			destroy(51, KILLED)
			assert.same({}, tick())
			assert.equal("armmoho", getState().missing[1].name)
			assert.is_truthy(getProblem():find("can build it"))
		end)

		it("adds buildings to those it has", function()
			addUnit(43, MEX, 2000, 2000)
			destroy(41, KILLED)
			local crew = set({ group = "crew", rebuild = { unit_ids = { 42, 43 } } })
			assert.equal(3, crew.standing_orders.rebuild.buildings)
			crew = set({ group = "crew", cancel = { "rebuild" }, rebuild = { unit_ids = { 43 } } })
			assert.equal(1, crew.standing_orders.rebuild.buildings)
		end)
	end)

	it("rebuilds only with a builder that gets there", function()
		addUnit(11, BUILDER, 900, 1000)
		addUnit(12, BUILDER, 3000, 1000)
		addUnit(41, MEX, 1000, 1000)
		set({ group = "crew", add = { 11, 12 }, rebuild = { unit_ids = { 41 } } })
		groups:onDestroyed(41, KILLED)
		units[41] = nil
		cutOffFrom[11] = 0
		assert.same({ 12 }, tick()[1].unitIDs)
	end)

	describe("claim metal", function()
		local function claim(params)
			return groups:set({
				group = "crew",
				add = { 11, 12 },
				claim_metal = table.merge({ name = "armmex", x = 1000, z = 1000, radius = 800 }, params or {}),
			})
		end

		before_each(function()
			addUnit(11, BUILDER, 900, 1000)
			addUnit(12, BUILDER, 1100, 1000)
			for i, x in ipairs({ 800, 1000, 1200, 3000 }) do
				spots.metal[i] = { x = x, z = 1000 }
			end
		end)

		it("sends each free builder to the nearest spot that nobody has or goes to", function()
			addUnit(41, MEX, 1000, 1000)
			addUnit(21, MOHO, 1200, 1000, ENEMY_TEAM)
			claim()
			local orders = tick()
			assert.equal(1, #orders)
			assert.same({ 11 }, orders[1].unitIDs)
			assert.equal(-MEX, orders[1].commandID)
			assert.near(800, orders[1].params[1], 1e-3)
			units[21] = nil
			assert.same({ 12 }, tick()[1].unitIDs)
			assert.is_true(groups:isStandingBy(11))
		end)

		it("leaves spots that a builder has no way to for the others, and says how many are left", function()
			cutOffFrom[11] = 0
			claim()
			assert.same({ 12 }, tick()[1].unitIDs)
			tick()
			assert.is_false(groups:isStandingBy(11))
			local order = groups:list({}).groups[1].standing_orders.claim_metal
			assert.equal(2, order.out_of_reach)
		end)

		it("lets builders count as idle once no spot is left", function()
			spots.metal = {}
			claim()
			tick()
			assert.is_false(groups:isStandingBy(11))
			spots.metal = { { x = 1000, z = 1000 } }
			assert.equal(1, #tick())
		end)

		it("keeps away for a minute from where a builder was lost, and from armed enemies", function()
			spots.metal = { { x = 1000, z = 1000 } }
			claim()
			assert.same({ 11 }, tick()[1].unitIDs)
			units[11] = nil
			assert.same({}, tick(50))
			addUnit(21, TANK, 1000, 1200, ENEMY_TEAM)
			assert.same({}, tick(30))
			units[21] = nil
			assert.same({ 12 }, tick()[1].unitIDs)
		end)

		it("keeps away for three minutes from where an enemy killed a builder, until it is set again", function()
			spots.metal = { { x = 1000, z = 1000 }, { x = 1700, z = 1000 } }
			claim()
			assert.equal(2, #tick())
			units[12].x, units[12].order = 1000, nil
			groups:onDestroyed(11, RECLAIMED)
			assert.is_nil(groups:list({}).groups[1].standing_orders.claim_metal.deadly_spots)
			groups:onDestroyed(11, nil)
			units[11] = nil
			addUnit(13, BUILDER, 1000, 1000)
			set({ group = "crew", add = { 13 } })
			assert.same({}, tick(170))
			assert.equal(2, groups:list({}).groups[1].standing_orders.claim_metal.deadly_spots)
			assert.is_false(groups:isStandingBy(13))
			assert.equal(2, #tick(10))
		end)

		it("puts a turret beside each extractor, on the side away from the start", function()
			addUnit(41, TURRET, 600, 1000)
			claim({ turret = "corllt" })
			local orders = tick()
			assert.equal(3, #orders) -- the first spot has one
			assert.same({ 12 }, orders[3].unitIDs)
			assert.equal(-TURRET, orders[3].commandID)
			assert.same({ "shift" }, orders[3].options)
			assert.near(orders[2].params[1] + 120, orders[3].params[1], 1e-3)
			assert.is_nil(claim({ turret = "armsolar" }))
			assert.is_nil(claim({ turret = "armstump" }))
		end)

		it("claims only what is inside the area that the group stays within", function()
			set({ group = "crew", add = { 11, 12 }, stay_within = { x = 1000, z = 1000, radius = 150 } })
			claim()
			assert.equal(1, #tick())
		end)

		it("leaves missing buildings to be rebuilt first", function()
			units[12] = nil
			addUnit(41, MEX, 2000, 2000)
			claim({})
			set({ group = "crew", rebuild = { unit_ids = { 41 } } })
			groups:onDestroyed(41, KILLED)
			units[41] = nil
			local orders = tick()
			assert.equal(1, #orders)
			assert.same({ 2000, 0, 2000, 0 }, orders[1].params)
		end)

		it("refuses what is no extractor, and maps without spots", function()
			assert.is_nil(claim({ name = "armstump" }))
			spots.isMetalMap = true
			assert.is_nil(claim())
		end)
	end)

	describe("defend", function()
		before_each(function()
			addUnit(11, TANK, 200, 200)
			addUnit(12, TANK, 1000, 1000)
			set({ group = "guard", add = { 11, 12 }, defend = { x = 1000, z = 1000, radius = 900 } })
			tick()
			arrive()
		end)

		it("waits at its post, meets intruders, and returns", function()
			assert.same({}, tick(20))
			assert.is_true(groups:isStandingBy(11))
			addUnit(21, TANK, 1500, 1000, ENEMY_TEAM)
			addUnit(22, TANK, 3000, 3000, ENEMY_TEAM)
			local orders = tick()
			assert.equal(1, #orders)
			assert.same({ 11, 12 }, orders[1].unitIDs)
			assert.equal(FIGHT, orders[1].commandID)
			assert.same({ 1500, 0, 1000 }, orders[1].params)
			assert.same({}, tick(5))
			units[21].x = 1000
			assert.near(1000, tick()[1].params[1], 1e-3)
			assert.same({ "standing_order_fired:defend" }, eventNames())
			arrive()
			units[21] = nil
			orders = tick(6)
			assert.equal(1, #orders)
			assert.same({ 1000, 0, 1000 }, orders[1].params)
		end)

		it("leaves alone a unit that got a direct order", function()
			groups:onDirectOrder({ 11 }, false)
			addUnit(21, TANK, 1500, 1000, ENEMY_TEAM)
			assert.same({ 12 }, tick()[1].unitIDs)
		end)

		it("has a unit back later when a person ordered it", function()
			tick()
			arrive()
			groups:onDirectOrder({ 11 }, true)
			units[11].x = 3000
			assert.same({}, tick(30))
			assert.same({ 11 }, tick()[1].unitIDs)
		end)

		describe("when it is strict", function()
			before_each(function()
				set({ group = "guard", defend = { x = 1000, z = 1000, radius = 900, strict = true } })
				tick()
				arrive()
				tick()
			end)

			it("turns back who follows an enemy out of the area, and has them fight again inside", function()
				addUnit(21, TANK, 1500, 1000, ENEMY_TEAM)
				assert.equal(FIGHT, tick()[1].commandID)
				units[11].x, units[21].x = 2000, 2300
				local orders = tick()
				assert.equal(1, #orders)
				assert.same({ 11 }, orders[1].unitIDs)
				assert.equal(MOVE, orders[1].commandID)
				assert.same({ 1720, 0, 1000 }, orders[1].params)
				assert.same({}, tick(3))

				units[11].x, units[21].x = 1850, 1600
				orders = tick()
				assert.same({ 11 }, orders[1].unitIDs)
				assert.equal(FIGHT, orders[1].commandID)
				assert.is_true(groups:standsFast(11))
				assert.is_true(groups:list({}).groups[1].standing_orders.defend.strict)
			end)

			it("lets a new member fight its way there", function()
				addUnit(13, TANK, 3500, 1000)
				set({ group = "guard", add = { 13 } })
				local orders = tick()
				assert.same({ 13 }, orders[1].unitIDs)
				assert.equal(FIGHT, orders[1].commandID)
				assert.same({}, tick(3))
			end)

			it("does not go after what shells it from outside", function()
				addUnit(21, TANK, 2200, 1000, ENEMY_TEAM)
				groups:onHit(11, 21)
				assert.same({}, tick(3))
				set({ group = "guard", defend = { x = 1000, z = 1000, radius = 900 } })
				tick()
				arrive()
				groups:onHit(11, 21)
				assert.equal(2200, tick()[1].params[1])
			end)

			it("refuses to help outside", function()
				local order = { x = 1000, z = 1000, radius = 900, strict = true, help_radius = 2000 }
				assert.matches(
					"does not go with help_radius",
					select(2, groups:set({ group = "guard", defend = order }))
				)
			end)
		end)

		it("does not go together with gathering for an attack", function()
			local attack = { count = 2, x = 100, z = 100, target_x = 200, target_z = 200 }
			assert.is_nil(groups:set({ group = "guard", attack_when_gathered = attack }))
			set({ group = "guard", attack_when_gathered = attack, cancel = { "defend" } })
			assert.is_nil(groups:list({}).groups[1].standing_orders.defend)
		end)

		it("goes to the help of builders within its reach, the nearest group first", function()
			set({ group = "guard", defend = { x = 1000, z = 1000, radius = 900, help_radius = 3000 } })
			addUnit(13, TANK, 2500, 2500)
			set({ group = "near", add = { 13 }, defend = { x = 2500, z = 2500, radius = 100, help_radius = 3000 } })
			addUnit(41, BUILDER, 3000, 2500)
			tick()
			groups:onHit(41)
			units[41] = nil
			local orders = tick()
			assert.equal(1, #orders)
			assert.same({ 13 }, orders[1].unitIDs)
			assert.equal(FIGHT, orders[1].commandID)
			assert.same({ 3000, 0, 2500 }, orders[1].params)
			assert.same({}, tick(30))
			arrive()
			assert.same({ 2500, 0, 2500 }, tick(8)[1].params)
		end)

		it("goes after what hits the team from outside the area", function()
			set({ group = "guard", defend = { x = 1000, z = 1000, radius = 500 } })
			tick(12)
			units[11].x, units[11].z, units[12].x, units[12].z = 1000, 1000, 1000, 1000
			addUnit(51, TANK, 2500, 1000, ENEMY_TEAM)
			groups:onHit(11, 51)
			local orders = tick()
			assert.same({ 11, 12 }, orders[1].unitIDs)
			assert.equal(FIGHT, orders[1].commandID)
			assert.same({ 2500, 0, 1000 }, orders[1].params)
		end)

		it("does not go after turrets, aircraft, what is far off, or a larger army", function()
			set({ group = "guard", defend = { x = 1000, z = 1000, radius = 500 } })
			tick(12)
			units[11].x, units[11].z, units[12].x, units[12].z = 1000, 1000, 1000, 1000
			addUnit(51, TURRET, 1700, 1000, ENEMY_TEAM)
			addUnit(52, PLANE, 1700, 1000, ENEMY_TEAM)
			addUnit(53, TANK, 3100, 1000, ENEMY_TEAM)
			for enemyID = 51, 53 do
				groups:onHit(11, enemyID)
			end
			assert.same({}, tick())
			for enemyID = 61, 64 do
				addUnit(enemyID, TANK, 2300, 1000, ENEMY_TEAM)
			end
			groups:onHit(11, 61)
			assert.same({}, tick())
			units[63], units[64] = nil, nil
			groups:onHit(11, 61)
			assert.equal(1, #tick())
		end)

		it("does not go to the help of tanks, of builders far off, or without being told to", function()
			addUnit(41, BUILDER, 3000, 1000)
			groups:onHit(41)
			assert.same({}, tick())
			set({ group = "guard", defend = { x = 1000, z = 1000, radius = 900, help_radius = 1500 } })
			tick(12)
			groups:onHit(41)
			units[12].x = 1100
			groups:onHit(12)
			assert.same({}, tick())
		end)
	end)

	describe("scout", function()
		before_each(function()
			addUnit(11, PLANE, 100, 100)
			set({ group = "eyes", add = { 11 }, scout = { x = 1000, z = 1000, radius = 800, every = 60 } })
		end)

		it("visits each place that was not in sight for a while, and comes home", function()
			local visited = {}
			isInSight = function(x, z)
				return units[11].x == x and units[11].z == z
			end
			for _ = 1, 5 do
				local order = tick()[1]
				visited[#visited + 1] = order.params[1] .. ":" .. order.params[3]
				arrive()
			end
			table.sort(visited)
			assert.same({ "100:100", "1500:1500", "1500:500", "500:1500", "500:500" }, table.getUniqueArray(visited))
			assert.same({}, tick(20))
			assert.is_true(groups:isStandingBy(11))
			assert.equal(1, #tick(60))
		end)

		it("keeps away for a while from where a scout was lost", function()
			addUnit(12, PLANE, 100, 100)
			local target = tick()[1].params
			groups:onDestroyed(11, KILLED)
			units[11] = nil
			set({ group = "eyes", add = { 12 } })
			assert.are_not.same(target, tick()[1].params)
		end)

		it("takes the whole map when no area is given, and refuses half an area", function()
			set({ group = "eyes", scout = {} })
			assert.equal(16, groups:list({}).groups[1].standing_orders.scout.places)
			assert.is_nil(groups:set({ group = "eyes", scout = { x = 5 } }))
			assert.is_nil(groups:set({ group = "eyes", scout = { every = 1 } }))
			assert.is_nil(groups:set({ group = "eyes", defend = { x = 5, z = 5, radius = 5 } }))
		end)
	end)

	it("has the other standing orders leave units alone that run from enemies, and tells of them", function()
		addUnit(11, TANK, 100, 2000)
		addUnit(12, TANK, 100, 2000)
		set({ group = "boss", add = { 11 }, evade = {}, defend = { x = 3000, z = 2000, radius = 500 } })
		assert.same({}, tick(3))
		assert.is_true(groups:isStandingBy(11))
		assert.same({ 11 }, groups:getEvading({ 11, 12 }))
		assert.is_nil(groups:getEvading({ 12 }))
		-- an order that they are to go through with goes first
		groups:onOrder({ 11 }, { commandID = MOVE, params = { 1, 0, 1 }, isCommitted = true })
		assert.is_nil(groups:getEvading({ 11 }))
	end)

	describe("avoid guns", function()
		before_each(function()
			addUnit(11, TANK, 100, 2000)
			remembered = { { unitID = 21, defID = CANNON, x = 2000, z = 2000 } }
			set({ group = "army", add = { 11 }, avoid_guns = {} })
			tick()
		end)

		local function drive(id, x, targetX)
			units[11].x = x
			units[11].order = { id = id, params = { targetX, 0, 2000 }, options = {} }
		end

		it("stops a unit that is about to come within reach, where it last was safe", function()
			drive(MOVE, 500, 4000)
			assert.same({}, tick())
			drive(MOVE, 560, 4000)
			local orders = tick()
			assert.same({ 500, 0, 2000 }, orders[1].params)
			assert.same({ "standing_order_fired:avoid_guns" }, eventNames())
			assert.equal(1, groups:list({}).groups[1].standing_orders.avoid_guns.held)
			arrive()
			assert.same({}, tick(20))
			remembered = {}
			tick()
			assert.equal(0, groups:list({}).groups[1].standing_orders.avoid_guns.held)
		end)

		it("stops a fight that leads past the gun, but not one that leads to it", function()
			drive(FIGHT, 560, 4000)
			assert.equal(MOVE, tick()[1].commandID)
			groups:onDirectOrder({ 11 }, false)
			drive(FIGHT, 600, 1900)
			assert.same({}, tick(5))
			units[11].order = { id = ATTACK, params = { 21 }, options = { internal = true } }
			units[21] = { team = ENEMY_TEAM, def = CANNON, x = 2000, z = 2000, health = 1 }
			assert.equal(1, #tick())
		end)

		it("does not send a unit back to where it was held", function()
			set({ group = "army", attack_when_gathered = { count = 2, x = 1500, z = 2000, target_x = 1, target_z = 1 } })
			tick()
			units[11].x = 560
			assert.equal(1, #tick(2))
			arrive()
			assert.same({}, tick(30))
		end)

		it("ignores light turrets, aircraft, and units that a person ordered", function()
			drive(MOVE, 560, 4000)
			groups:onDirectOrder({ 11 }, true)
			assert.same({}, tick(5))
			units[11].order = nil
			assert.same({}, tick(5))
			groups:onDirectOrder({ 11 }, false)
			assert.equal(1, #tick(3))
			remembered[1].defID = TURRET
			units[11].x = 1900
			assert.same({}, tick(5))
			remembered[1].defID = CANNON
			units[11].def = PLANE
			assert.same({}, tick(5))
		end)
	end)

	describe("balance economy", function()
		before_each(function()
			addUnit(11, BUILDER, 100, 100)
			addUnit(12, BUILDER, 200, 100)
			set({
				group = "crew",
				add = { 11, 12 },
				balance_economy = {
					x = 500,
					z = 500,
					radius = 300,
					power = "armsolar",
					build_power = "armnanotc",
					limit = 2,
				},
			})
		end)

		local function getState()
			return groups:list({}).groups[1].standing_orders.balance_economy
		end

		local function finishBuilding(unitID, def)
			addUnit(unitID, def, 500, 500)
			units[11].order, units[12].order = nil, nil
		end

		it("has all free builders put up one power plant before energy runs out", function()
			assert.same({}, tick(5))
			resources.energy = { 200, 1000, 30, 20 }
			local orders = tick()
			assert.equal(2, #orders)
			assert.equal(-SOLAR, orders[1].commandID)
			assert.same(orders[1].params, orders[2].params)
			assert.same({ "standing_order_fired:balance_economy" }, eventNames())
			assert.equal("armsolar", getState().building)
			finishBuilding(41, SOLAR)
			assert.same({}, tick(9))
			assert.equal(1, getState().built)
			assert.equal(-SOLAR, tick(2)[1].commandID)
		end)

		it("adds build power when metal piles up, unless energy is short", function()
			resources.metal = { 700, 1000, 5, 10 }
			resources.energy = { 0, 1000, 30, 20 }
			assert.equal(-SOLAR, tick()[1].commandID)
			finishBuilding(41, SOLAR)
			resources.energy = { 0, 1000, 20, 20 }
			assert.equal(-NANO, tick(11)[1].commandID)
		end)

		it("ends at the limit", function()
			resources.energy = { 0, 1000, 30, 20 }
			tick()
			finishBuilding(41, SOLAR)
			tick(11)
			units[41] = nil
			tick(1)
			finishBuilding(42, SOLAR)
			tick()
			assert.is_nil(getState())
			assert.equal("standing_order_ended:balance_economy", eventNames()[3])
			assert.is_false(groups:isStandingBy(11))
		end)

		it("has another builder go on when the first is lost", function()
			resources.energy = { 0, 1000, 30, 20 }
			units[12].order = { id = MOVE, params = { 9, 0, 9 }, options = {} }
			assert.same({ 11 }, tick()[1].unitIDs)
			units[11], units[12].order = nil, nil
			local orders = tick(5)
			assert.same({ 12 }, orders[#orders].unitIDs)
		end)

		it("refuses names that do not fit", function()
			for _, params in ipairs({
				{},
				{ power = "armnanotc" },
				{ build_power = "armsolar" },
				{ power = "armstump" },
			}) do
				params.x, params.z, params.radius = 500, 500, 300
				assert.is_nil(groups:set({ group = "crew", balance_economy = params }))
			end
		end)
	end)

	describe("stay within", function()
		before_each(function()
			addUnit(11, BUILDER, 1000, 1000)
			set({ group = "boss", add = { 11 }, stay_within = { x = 1000, z = 1000, radius = 500 } })
		end)

		it("turns a unit back that leaves, also one with a direct order, and tells once", function()
			assert.same({}, tick(3))
			units[11].x, units[11].order = 1600, { id = MOVE, params = { 3000, 0, 1000 } }
			groups:onDirectOrder({ 11 }, false)
			local orders = tick()
			assert.equal(1, #orders)
			assert.equal(MOVE, orders[1].commandID)
			assert.near(1400, orders[1].params[1], 1e-3)
			assert.same({}, tick(5))
			units[11].order = { id = MOVE, params = { 3000, 0, 1000 } }
			groups:onDirectOrder({ 11 }, false)
			assert.equal(1, #tick())
			assert.same({ "standing_order_fired:stay_within" }, eventNames())
			assert.equal(1, groups:list({}).groups[1].standing_orders.stay_within.outside)
			arrive()
			assert.same({}, tick(20))
		end)

		it("has a unit that is stuck go to the middle", function()
			units[11].x = 1600
			tick()
			units[11].order = nil
			assert.near(1000, tick(10)[1].params[1], 1e-3)
		end)

		it("leaves alone what a person ordered", function()
			units[11].x, units[11].order = 1600, { id = MOVE, params = { 3000, 0, 1000 } }
			groups:onDirectOrder({ 11 }, true)
			assert.same({}, tick(5))
		end)

		it("lets a unit leave that retreats", function()
			set({ group = "boss", retreat = { x = 3000, z = 1000 } })
			units[11].health = 0.1
			assert.near(3000, tick()[1].params[1], 1e-3)
			units[11].x = 1600
			assert.same({}, tick(5))
		end)

		it("says where a unit may go, and refuses what would send the group elsewhere", function()
			assert.is_true(groups:mayGo(11, 1500, 1000))
			assert.is_false(groups:mayGo(11, 1600, 1000))
			assert.is_true(groups:mayGo(11, 1600, 1000, 100))
			assert.is_true(groups:mayGo(99, 3000, 1000))
			assert.is_nil(groups:set({ group = "boss", defend = { x = 1, z = 1, radius = 100 } }))
			assert.is_nil(groups:set({ group = "boss", stay_within = { x = 1, z = 1 } }))
			groups:setScripted("boss", true)
			set({ group = "boss", stay_within = { x = 1, z = 1, radius = 100 } })
		end)
	end)

	describe("reclaim", function()
		before_each(function()
			addUnit(11, BUILDER, 100, 100)
			addUnit(12, TANK, 100, 100)
			features = {
				[1] = { x = 400, z = 100, metal = 50 },
				[2] = { x = 200, z = 100, metal = 50 },
				[3] = { x = 300, z = 100, metal = 0 },
				[4] = { x = 3000, z = 100, metal = 50 },
			}
			set({ group = "crew", add = { 11, 12 }, reclaim = { x = 100, z = 100, radius = 1000 } })
		end)

		local function getTargets(orders)
			return table.map(orders, function(order)
				return order.params[1] - MAX_UNITS
			end)
		end

		it("sends free builders to the wrecks in the area, nearest first, and waits for more", function()
			assert.same({ 2, 1 }, getTargets(tick()))
			assert.same({}, tick(10))
			features = {}
			units[11].order = nil
			assert.same({}, tick(5))
			assert.is_true(groups:isStandingBy(11))
			features = { [5] = { x = 100, z = 100, metal = 5 } }
			assert.same({ 5 }, getTargets(tick()))
		end)

		it("tries again later what nobody got to", function()
			tick(4)
			units[11].order = nil
			assert.same({}, tick(50))
			assert.same({ 2, 1 }, getTargets(tick(15)))
		end)

		it("holds off while enemies are near, or metal would be lost", function()
			addUnit(21, TANK, 250, 100, ENEMY_TEAM)
			assert.same({}, tick(3))
			units[21] = nil
			resources.metal[1] = 990
			assert.same({}, tick(20))
			assert.is_string(groups:list({}).groups[1].standing_orders.reclaim.waiting_for)
			resources.metal[1] = 500
			assert.equal(2, #tick())
		end)
	end)

	describe("withdraw", function()
		before_each(function()
			for unitID = 11, 14 do
				addUnit(unitID, TANK, 2000, 2000)
			end
			set({ group = "army", add = { 11, 12, 13, 14 }, withdraw = HOME })
			front = { x = 2000, z = 2000 }
		end)

		it("takes the whole group back once it is outmatched, and lets it go when it is there", function()
			groups:onDirectOrder({ 11, 12, 13, 14 }, false)
			advantage = 0.7
			assert.equal(0, #tick(3))
			advantage = 0.4
			assert.equal(0, #tick())
			tick()
			assert.equal(1, #given)
			assert.same({ 11, 12, 13, 14 }, given[1].unitIDs)
			assert.equal(MOVE, given[1].commandID)
			assert.equal(100, given[1].params[1])
			assert.same({
				event = "outmatched",
				action = "withdrew",
				group = "army",
				count = 4,
				advantage = 0.4,
				enemies = { corbull = 7 },
				x = 2000,
				z = 2000,
				to_x = 100,
				to_z = 100,
			}, events[1])
			assert.is_true(groups:isStandingBy(11))
			assert.equal(4, groups:list({}).groups[1].standing_orders.withdraw.withdrawing)
			arrive()
			tick()
			assert.is_false(groups:isStandingBy(11))
			front = { x = 300, z = 100 } -- it has nowhere better to go
			assert.equal(0, #tick(5))
			assert.equal(1, #events)
		end)

		it("looks between the seconds too", function()
			assert.is_true(groups:hasFronts())
			advantage = 0.4
			tick()
			groups:watchFronts()
			assert.equal("withdrew", events[1].action)
			set({ group = "army", cancel = { "withdraw" } })
			assert.is_false(groups:hasFronts())
		end)

		it("keeps an order to the group from sending it back, but not one to its units", function()
			advantage = 0.4
			tick(2)
			assert.matches("withdraws from stronger enemies", select(2, groups:getOrderable("army")))
			assert.equal(4, #groups:getOrderable("army", true))
			groups:onDirectOrder({ 11 }, false)
			units[11].order = { id = FIGHT, params = { 2000, 0, 2000 } }
			assert.equal(0, #tick(3))
			assert.same({ 11 }, (groups:getOrderable("army")))
			units[11].order = nil
			tick(7)
			assert.equal(MOVE, units[11].order.id)
		end)

		it("leaves alone who is to go through with an attack, until that is over", function()
			local function fight(unitID, isCommitted)
				units[unitID].order = { id = FIGHT, params = { 2500, 0, 2000 } }
				groups:onOrder({ unitID }, { commandID = FIGHT, params = { 2500, 0, 2000 }, isCommitted = isCommitted })
				groups:onDirectOrder({ unitID }, false)
			end
			fight(11, true)
			fight(12, false)
			advantage = 0.4
			tick(3)
			assert.same({ 12, 13, 14 }, given[1].unitIDs)
			assert.is_true(groups:standsFast(11))
			assert.is_false(groups:standsFast(12))

			set({ group = "army", retreat = HOME })
			units[11].health = 0.1
			assert.same({}, tick(3))
			units[11].order = nil
			assert.same({ 11 }, tick()[1].unitIDs)
		end)

		it("leaves alone who a person ordered, and takes along who joins", function()
			groups:onDirectOrder({ 11 }, true)
			advantage = 0.4
			tick(2)
			assert.same({ 12, 13, 14 }, given[1].unitIDs)
			addUnit(15, TANK, 2000, 2000)
			set({ group = "army", add = { 15 } })
			assert.same({ 15 }, tick()[1].unitIDs)
		end)

		it("holds back an attack on stronger enemies, says so once, and goes when it is strong enough", function()
			front, advantage = nil, 0.8
			local target = { count = 4, x = 2000, z = 2000, target_x = 4000, target_z = 4000 }
			set({ group = "army", attack_when_gathered = target })
			tick(5)
			assert.same({ "outmatched:army" }, eventNames())
			assert.equal("held", events[1].action)
			assert.equal(4000, events[1].x)
			assert.matches("0.80", groups:list({}).groups[1].standing_orders.withdraw.waiting_for)
			advantage = 0.9
			tick()
			assert.equal(FIGHT, given[1].commandID)
			assert.is_nil(groups:list({}).groups[1].standing_orders.withdraw.waiting_for)
		end)

		it("does not send defenders at stronger intruders", function()
			front, advantage = nil, 0.5
			set({ group = "army", defend = { x = 2000, z = 2000, radius = 1500 } })
			arrive()
			addUnit(21, TANK, 3000, 2000, ENEMY_TEAM)
			tick(12)
			assert.same(
				{},
				table.filterArray(given, function(order)
					return order.params[1] == 3000
				end)
			)
			advantage = 1
			tick()
			assert.equal(3000, given[1].params[1])
		end)

		it("goes on beside a script, which then has no units", function()
			assert.is_true((groups:canScript("army")))
			groups:setScripted("army", true)
			advantage = 0.4
			tick(2)
			assert.same({}, groups:getScripted("army"))
			assert.is_true(groups:isAway("army"))
		end)

		it("ends with cancel, and refuses what makes no sense", function()
			advantage = 0.4
			tick(2)
			set({ group = "army", cancel = { "withdraw" } })
			assert.equal(4, #groups:getOrderable("army"))
			assert.is_nil(groups:set({ group = "army", withdraw = { x = 1, z = 1, below = 0 } }))
			assert.is_nil(groups:set({ group = "army", withdraw = { x = -1, z = 1 } }))
		end)
	end)

	it("lends a script the members that nothing else moves", function()
		addUnit(1, TANK, 100, 100)
		addUnit(2, TANK, 100, 100)
		addUnit(3, TANK, 100, 100)
		set({ group = "a", add = { 1, 2, 3 }, retreat = HOME })
		assert.is_true(groups:canScript("a"))
		assert.is_false(groups:canScript("b"))
		groups:setScripted("a", true)
		assert.is_true(groups:isStandingBy(1))
		units[2].health = 0.1
		tick()
		groups:onDirectOrder({ 3 }, true)
		assert.are.same({ 1 }, groups:getScripted("a"))
		assert.is_false(groups:isAway("a"))
		set({ group = "a", add = { 3 } })
		assert.are.same({ a = { 3 } }, returned)
		assert.are.same({ 1, 3 }, groups:getScripted("a"))
	end)

	it("lends a script its units again after a direct order", function()
		addUnit(1, TANK, 100, 100)
		addUnit(2, TANK, 100, 100)
		set({ group = "a", add = { 1, 2 } })
		groups:setScripted("a", true)
		assert.are.same({ "a" }, groups:onDirectOrder({ 1, 2 }, false))
		units[2].order = { id = MOVE, params = { 900, 0, 900 }, options = {} }
		assert.is_true(groups:isAway("a"))
		tick(5)
		assert.are.same({}, returned)
		tick()
		assert.are.same({ a = { 1 } }, returned)
		assert.are.same({ 1 }, groups:getScripted("a"))
		assert.is_false(groups:isAway("a"))
		groups:callTogether("a")
		assert.are.same({ 1, 2 }, groups:getScripted("a"))
		units = {}
		assert.is_false(groups:isAway("a"))
	end)

	it("lets a group have a script or a standing order that commands all of it, not both", function()
		addUnit(1, TANK, 100, 100)
		set({ group = "a", add = { 1 }, defend = { x = 100, z = 100, radius = 500 } })
		local canScript, err = groups:canScript("a")
		assert.is_false(canScript)
		assert.matches("defend", err)
		set({ group = "a", cancel = { "defend" }, avoid_guns = {} })
		assert.is_true(groups:canScript("a"))
		groups:setScripted("a", true)
		local result, setErr = groups:set({ group = "a", defend = { x = 100, z = 100, radius = 500 } })
		assert.is_nil(result)
		assert.matches("stop_script", setErr)
		assert.is_true(set({ group = "a", retreat = HOME }).script)
	end)

	it("lends a script a unit that turned back from a gun, once it waits", function()
		addUnit(1, TANK, 100, 100)
		remembered = { { unitID = 50, defID = CANNON, x = 2000, z = 100 } }
		set({ group = "a", add = { 1 }, avoid_guns = {} })
		groups:setScripted("a", true)
		tick()
		units[1].x = 1000
		tick()
		assert.are.same({}, groups:getScripted("a"))
		arrive()
		assert.are.same({ 1 }, groups:getScripted("a"))
		groups:onScriptOrder({ 1 })
		assert.are.equal(0, groups:list({ group = "a" }).groups[1].standing_orders.avoid_guns.held)
	end)
end)
