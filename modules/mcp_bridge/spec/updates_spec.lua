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
		updates:record({ event = "unit_destroyed", unit_id = 1, name = "armpw", x = 1, z = 1 }, 31 * SECOND)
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

	it("restarts the schedule after an update that an event caused", function()
		updates:record({ event = "game_start" }, 0)
		runTo(39)
		assert.equal(1, #sent)
		runTo(40, 40)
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
		for _, current in ipairs({ 0, 5, 0, 50, 0 }) do
			updates:checkResource("metal", current, 100, 1)
		end
		updates:checkResource("energy", 100, 100, 1)
		updates:send("schedule", 2)
		local names = {}
		for i, event in ipairs(sent[1].events) do
			names[i] = event.event .. " " .. event.resource
		end
		assert.same({ "resource_low metal", "resource_low metal", "resource_full energy" }, names)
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
