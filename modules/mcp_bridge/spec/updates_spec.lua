local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local SECOND = 30

describe("MCP bridge updates", function()
	local updates ---@type McpUpdates
	local sent ---@type table[]
	local idle ---@type table<integer, boolean>

	before_each(function()
		sent, idle = {}, {}
		local env = SpecEnv.new({ Game = { gameSpeed = SECOND } })
		updates = SpecEnv.include(env, "modules/mcp_bridge/updates.lua").new({
			getSummary = function()
				return { marker = true }
			end,
			isIdle = function(unitID)
				return idle[unitID] == true
			end,
			getOpening = function()
				return { spots = 3 }
			end,
			assessFight = function(x)
				return { advantage = x == 10 and 1.5 or nil, enemies = x == 10 and { corak = 2 } or {} }
			end,
			send = function(message)
				sent[#sent + 1] = message
			end,
		})
		updates:configure({ interval_seconds = 30, min_gap_seconds = 10 })
	end)

	local function runTo(lastSecond, firstSecond)
		for second = firstSecond or 1, lastSecond do
			updates:tick(second * SECOND)
		end
	end

	it("sends a summary on every interval, even when nothing happened", function()
		runTo(60)
		assert.equal(2, #sent)
		assert.equal("schedule", sent[1].reason)
		assert.same({ marker = true }, sent[1].summary)
		assert.same({}, sent[1].events)
	end)

	it("keeps an event that wakes nobody for the scheduled update", function()
		updates:record({ event = "unit_finished", unit_id = 1, name = "armpw", x = 1, z = 1 }, 15)
		runTo(29)
		assert.equal(0, #sent)
		runTo(30, 30)
		assert.equal("schedule", sent[1].reason)
		assert.equal(1, sent[1].events[1].unit_id)
	end)

	it("sends a waking event as soon as the gap since the last update allows", function()
		runTo(30)
		updates:record({ event = "group_empty", group = "army" }, 31 * SECOND)
		runTo(39, 31)
		assert.equal(1, #sent)
		runTo(40, 40)
		assert.equal("event", sent[2].reason)
		assert.equal(31, sent[2].events[1].time)
	end)

	it("does not wait for the gap with the launch of an enemy's nuke, and counts those that follow", function()
		runTo(30)
		updates:record({ event = "enemy_nuke_launched" }, 30 * SECOND)
		updates:record({ event = "enemy_nuke_launched" }, 30 * SECOND)
		runTo(31, 31)
		assert.equal("event", sent[2].reason)
		assert.equal(2, sent[2].events[1].count)
	end)

	it("tells of the start of the match at once, with what the first orders need", function()
		updates:record({ event = "game_start" }, 0)
		runTo(1)
		assert.equal("game_start", sent[1].events[1].event)
		assert.same({ spots = 3 }, sent[1].opening)
		updates:record({ event = "group_empty", group = "army" }, 2 * SECOND)
		runTo(10, 2)
		assert.equal(1, #sent)
		runTo(11, 11)
		assert.is_nil(sent[2].opening)
	end)

	it("hurries only as long as an event is worth it", function()
		idle[7] = true
		updates:record({ event = "unit_idle", unit_id = 7, name = "armvp", x = 1, z = 1 }, 1)
		updates:hurry()
		runTo(1)
		assert.equal(1, #sent)

		updates:record({ event = "unit_idle", unit_id = 8, name = "armvp", x = 1, z = 1 }, 2 * SECOND)
		updates:hurry()
		runTo(2, 2)
		updates:record({ event = "group_empty", group = "army" }, 3 * SECOND)
		runTo(10, 3)
		assert.equal(1, #sent)
	end)

	local function hit(x, second, isMinor)
		updates:record({ event = "under_attack", name = "armpw", x = x, z = 10 }, second * SECOND, isMinor)
		updates:tick(second * SECOND)
	end

	it("tells of a new fight at once, and of the hits that follow in it after the gap", function()
		runTo(30)
		hit(10, 31)
		assert.equal(2, #sent)
		hit(500, 32)
		assert.equal(2, #sent)
		hit(1300, 33) -- a raid beside the fight
		assert.equal(3, #sent)
		runTo(63, 34)
		assert.equal(4, #sent)
		hit(10, 64)
		assert.equal(5, #sent)
	end)

	it("tells at once that an army is losing or withdraws, also in a fight that it knows of", function()
		runTo(30)
		hit(10, 31)
		assert.equal(2, #sent)
		updates:record({ event = "heavy_losses", group = "army", lost = 0.25 }, 32 * SECOND)
		runTo(32, 32)
		assert.equal(3, #sent)
		updates:record({ event = "outmatched", group = "army", action = "withdrew" }, 33 * SECOND)
		runTo(33, 33)
		assert.equal(4, #sent)
	end)

	it("tells of an attack on a minor building at once when it goes on", function()
		runTo(30)
		hit(10, 31, true)
		hit(10, 32, true)
		assert.equal(1, #sent)
		hit(10, 33, true)
		assert.equal(2, #sent)
	end)

	it("sends updates fast while the client steers a fight, and then as before", function()
		runTo(30)
		assert.is_nil(updates:setMicro(10, 30 * SECOND))
		hit(10, 31)
		updates:record({ event = "group_empty", group = "army" }, 32 * SECOND)
		runTo(32, 32)
		assert.equal(3, #sent)
		runTo(37, 33)
		assert.equal(4, #sent)
		runTo(40, 38)
		hit(10, 41)
		assert.equal(4, #sent)

		updates:setMicro(100, 41 * SECOND)
		updates:setMicro(0, 41 * SECOND)
		runTo(46, 42)
		assert.equal(4, #sent)
		for _, seconds in ipairs({ -1, 301, "10" }) do
			assert.matches("micro_seconds must be", updates:setMicro(seconds, 0))
		end
	end)

	it("restarts the schedule after an update that an event caused", function()
		updates:record({ event = "game_start" }, 0)
		runTo(30)
		assert.equal(1, #sent)
		runTo(31, 31)
		assert.equal(2, #sent)
	end)

	it("neither wakes for nor reports a unit that has orders again", function()
		updates:record({ event = "unit_idle", unit_id = 7, name = "armck", x = 1, z = 1 }, 1)
		runTo(29)
		assert.equal(0, #sent)
		runTo(30, 30)
		assert.same({}, sent[1].events)
	end)

	it("wakes for a unit that is still idle", function()
		idle[7] = true
		updates:record({ event = "unit_idle", unit_id = 7, name = "armck", x = 1, z = 1 }, 1)
		runTo(10)
		assert.equal(7, sent[1].events[1].unit_id)
	end)

	it("merges attacks near each other into one event naming the units", function()
		updates:record({ event = "under_attack", unit_id = 1, name = "armpw", x = 10, z = 10 }, 1)
		updates:record({ event = "under_attack", unit_id = 2, name = "armck", x = 20, z = 10 }, 2)
		updates:record({ event = "under_attack", unit_id = 1, name = "armpw", x = 30, z = 10 }, 3)
		updates:record({ event = "under_attack", unit_id = 3, name = "armpw", x = 5000, z = 10 }, 4)
		updates:send("event", 5)
		local events = sent[1].events
		assert.equal(2, #events)
		assert.equal(3, events[1].count)
		assert.same({ "armpw", "armck" }, events[1].names)
	end)

	it("merges what a group does by a standing order until it is sent", function()
		for _, name in ipairs({ "armstump", "armbull", "armstump" }) do
			updates:record(
				{ event = "standing_order_fired", group = "army", order = "retreat", name = name, x = 1, z = 1 },
				15
			)
		end
		updates:record({ event = "standing_order_fired", group = "raid", order = "retreat", name = "armpw" }, 15)
		updates:record({ event = "standing_order_ended", group = "army", order = "rebuild", reason = "Done" }, 15)
		runTo(10)
		local events = sent[1].events
		assert.equal(3, #events)
		assert.equal(3, events[1].count)
		assert.same({ "armstump", "armbull" }, events[1].names)
	end)

	it("lists each known attacker once, and says when there were others", function()
		for i, attacker in ipairs({ { unit_id = 8, name = "corllt" }, { unit_id = 8, name = "corllt" }, {} }) do
			updates:record({ event = "under_attack", name = "armpw", x = 10, z = 10, attacker = attacker }, i)
		end
		updates:record({ event = "unit_destroyed", unit_id = 1, name = "armpw", x = 10, z = 10 }, 4)
		updates:send("event", 5)
		local attack, loss = sent[1].events[1], sent[1].events[2]
		assert.same({ { unit_id = 8, name = "corllt" } }, attack.attackers)
		assert.is_true(attack.unknown_attacker)
		assert.is_nil(attack.attacker)
		assert.is_nil(loss.attackers)
		assert.is_nil(loss.unknown_attacker)
	end)

	it("keeps the longest range for each direction that unknown attackers hit from", function()
		for i, attacker in ipairs({
			{ direction = "N", min_range = 300 },
			{ direction = "NE", min_range = 600 },
			{},
			{ direction = "N", min_range = 450 },
			{ direction = "N", min_range = 400 },
		}) do
			updates:record({ event = "under_attack", name = "armpw", x = 10, z = 10, attacker = attacker }, i)
		end
		updates:send("event", 5)
		assert.same({ N = 450, NE = 600 }, sent[1].events[1].unknown_attacker)
	end)

	it("tells what unknown attackers shoot with, by direction", function()
		for i, weapon in ipairs({ "plasma", "plasma", "laser" }) do
			local attacker = { direction = "N", min_range = 100 * i, weapon = weapon }
			updates:record({ event = "under_attack", name = "armpw", x = 10, z = 10, attacker = attacker }, i)
		end
		updates:send("event", 5)
		assert.same({ ["N plasma"] = 200, ["N laser"] = 300 }, sent[1].events[1].unknown_attacker)
	end)

	describe("while the client steers a fight", function()
		local function record(name, second, fields, metal)
			local event = { event = name, name = "armpw", x = 10, z = 10 }
			for key, value in pairs(fields or {}) do
				event[key] = value
			end
			updates:record(event, second * SECOND, false, metal)
		end

		it("tells of the first hits at once, and then sums the fight up every 5 seconds", function()
			updates:setMicro(60, 0)
			record("under_attack", 1)
			record("under_attack", 1)
			runTo(1)
			assert.equal(1, #sent)
			assert.equal("under_attack", sent[1].events[1].event)
			assert.equal(2, sent[1].events[1].count)
			assert.equal(1, #sent[1].events)

			for second = 2, 5 do
				record("under_attack", second, { attacker = { direction = "N", min_range = 300, weapon = "plasma" } })
				runTo(second, second)
			end
			record("unit_destroyed", 5, {}, 50.4)
			record("enemy_destroyed", 5, { name = "corak", x = 1000 }, 40)
			record("enemy_destroyed", 5, { name = "corak", x = 1000 }, 40)
			assert.equal(1, #sent)
			runTo(6, 6)
			assert.equal(2, #sent)
			assert.same({
				{
					event = "fight",
					frame = 6 * SECOND,
					time = 6,
					since = 2,
					x = 10,
					z = 10,
					metal_lost = 50,
					metal_killed = 80,
					lost = { armpw = 1 },
					killed = { corak = 2 },
					unknown_attacker = { ["N plasma"] = 300 },
					advantage = 1.5,
					enemies = { corak = 2 },
				},
			}, sent[2].events)
			runTo(11, 7)
			assert.same({}, sent[3].events)
		end)

		it("hears of a new fight elsewhere at once", function()
			updates:setMicro(60, 0)
			record("under_attack", 1)
			runTo(1)
			record("under_attack", 2)
			record("under_attack", 2, { x = 5000 })
			runTo(2, 2)
			assert.equal(2, #sent)
			assert.equal(5000, sent[2].events[1].x)
			assert.equal("fight", sent[2].events[2].event)
		end)

		it("sums up kills before the first hit, which is still news at once", function()
			updates:setMicro(60, 0)
			record("enemy_destroyed", 1, { x = 200 }, 40)
			runTo(5)
			assert.equal(40, sent[1].events[1].metal_killed)
			assert.is_nil(sent[1].events[1].advantage)
			assert.is_nil(sent[1].events[1].enemies)
			record("under_attack", 6)
			runTo(6, 6)
			assert.equal("under_attack", sent[2].events[1].event)
		end)

		it("counts no enemy that was not killed", function()
			updates:setMicro(60, 0)
			record("enemy_destroyed", 1)
			runTo(5)
			assert.equal("enemy_destroyed", sent[1].events[1].event)
		end)

		it("sends the last sum soon after it is over, and events as before from then on", function()
			updates:setMicro(3, 0)
			record("under_attack", 1)
			runTo(1)
			record("under_attack", 2)
			runTo(6, 2)
			assert.equal(2, #sent)
			assert.equal("fight", sent[2].events[1].event)
			record("under_attack", 7)
			runTo(15, 7)
			assert.equal(2, #sent)
			runTo(16, 16)
			assert.equal("under_attack", sent[3].events[1].event)
		end)
	end)

	it("wakes for hits on a minor building only when they go on, or hit something else too", function()
		local function hit(isMinor)
			updates:record({ event = "under_attack", name = "armsolar", x = 10, z = 10 }, 1, isMinor)
		end
		hit(true)
		hit(true)
		runTo(29)
		assert.equal(0, #sent)
		hit(true)
		runTo(29, 29)
		assert.equal("event", sent[1].reason)
		assert.equal(3, sent[1].events[1].count)

		hit(true)
		hit(false)
		runTo(39, 30)
		assert.equal(2, #sent)
	end)

	it("starts a new merged event after an update", function()
		local attack = { event = "enemy_spotted", unit_id = 1, name = "corak", x = 10, z = 10 }
		updates:record(attack, 1)
		updates:send("event", 5)
		updates:record({ event = "enemy_spotted", unit_id = 2, name = "corak", x = 10, z = 10 }, 6)
		updates:send("event", 7)
		assert.equal(1, sent[2].events[1].count)
	end)

	it("drops the oldest events past the cap and says how many", function()
		for unitID = 1, 203 do
			updates:record({ event = "unit_finished", unit_id = unitID, name = "armpw", x = 1, z = 1 }, 1)
		end
		updates:send("schedule", 2)
		assert.equal(200, #sent[1].events)
		assert.equal(3, sent[1].dropped_events)
		assert.equal(4, sent[1].events[1].unit_id)
	end)

	it("reports a resource once until it has recovered", function()
		local function getDemand()
			return { armlab = 7 }
		end
		for _, current in ipairs({ 0, 5, 0, 50, 0 }) do
			updates:checkResource("metal", current, 100, 1, getDemand)
		end
		updates:checkResource("energy", 100, 100, 1, getDemand)
		updates:send("schedule", 2)
		local names = {}
		for i, event in ipairs(sent[1].events) do
			names[i] = event.event .. " " .. event.resource
		end
		assert.same({ "resource_low metal", "resource_low metal", "resource_full energy" }, names)
		assert.same({ armlab = 7 }, sent[1].events[1].wanted_by)
		assert.is_nil(sent[1].events[3].wanted_by)
	end)

	it("changes only the settings it is given", function()
		local settings = updates:configure({ interval_seconds = 60, wake_on = { "resource_low" } })
		assert.same({ interval_seconds = 60, min_gap_seconds = 10, wake_on = { "resource_low" } }, settings)
		updates:record({ event = "unit_destroyed", unit_id = 1, name = "armpw", x = 1, z = 1 }, 1)
		runTo(59)
		assert.equal(0, #sent)
	end)

	it("refuses settings out of range and event names that do not exist", function()
		for _, params in ipairs({
			{ interval_seconds = 1 },
			{ min_gap_seconds = 500 },
			{ interval_seconds = "10" },
			{ wake_on = { "nonsense" } },
		}) do
			local settings, err = updates:configure(params)
			assert.is_nil(settings)
			assert.is_string(err)
		end
	end)
end)
