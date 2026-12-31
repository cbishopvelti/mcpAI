local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local MY_TEAM = 0

describe("MCP bridge scripts", function()
	local scripts ---@type McpScripts
	local mine ---@type UnitID[] what the group's script may command
	local given ---@type table[]
	local events ---@type table[]
	local frame ---@type integer
	local milliseconds ---@type number what the clock shows
	local secondsPerQuery ---@type number
	local canScript ---@type string? why not
	local isScripted ---@type table<string, boolean>
	local isAway ---@type boolean
	local saved ---@type table<string, table> the scripts in the library
	local recorded ---@type table<string, table<string, integer>>

	before_each(function()
		mine, given, events, frame, milliseconds = { 1, 2 }, {}, {}, 3000, 0
		secondsPerQuery, canScript, isScripted = 0, nil, {}
		saved, recorded, isAway = {}, {}, false
		local env = SpecEnv.new({
			Game = { gameSpeed = 30 },
			Spring = {
				GetGameFrame = function()
					return frame, 0
				end,
				GetTimer = function()
					return milliseconds
				end,
				DiffTimers = function(a, b)
					return a - b
				end,
				GetUnitDefID = function(unitID)
					return unitID == 50 and 7 or nil
				end,
				GetUnitPosition = function(unitID)
					return unitID, 0, 0
				end,
			},
			includes = {
				["modules/mcp_bridge/orders.lua"] = {
					give_orders = function(teamID, params)
						assert.are.equal(MY_TEAM, teamID)
						local results = {}
						for i, order in ipairs(params.orders) do
							given[#given + 1] = order
							local isKnown = order.command ~= "fly"
							results[i] = { ok = isKnown, error = not isKnown and "Unknown command: fly" or nil }
						end
						return { results = results }
					end,
				},
				["modules/mcp_bridge/queries.lua"] = {
					get_summary = function(teamID)
						milliseconds = milliseconds + secondsPerQuery * 1000
						return { team_id = teamID }
					end,
					get_unit = function(_, params)
						if params.unit_id ~= 1 then
							return nil, "Unit is not visible"
						end
						return { health = ("abc"):rep(2) }
					end,
				},
				["modules/mcp_bridge/standing_orders/troops.lua"] = {
					GetEnemies = function()
						return { 60, 50 }
					end,
					GetDefType = function()
						return { name = "armmex", range = 0, isMobile = false }
					end,
					GetDistance = function(unitID, x)
						return math.abs(unitID - x)
					end,
				},
			},
		})
		local Scripts = SpecEnv.include(env, "modules/mcp_bridge/scripts/runner.lua")
		local groups = {
			canScript = function()
				return canScript == nil, canScript
			end,
			isScripted = function(_, name)
				return isScripted[name] == true
			end,
			setScripted = function(_, name, value)
				isScripted[name] = value
			end,
			getScripted = function()
				return mine
			end,
			onScriptOrder = function() end,
			callTogether = function() end,
			isAway = function()
				return isAway
			end,
			getScriptGroup = function(_, unitID)
				return table.contains(mine, unitID) and next(isScripted) or nil
			end,
		}
		local library = {
			get = function(name)
				return saved[name]
			end,
			checkSave = function(name)
				return name == "taken" and "It is not yours" or nil
			end,
			save = function(name, description, code)
				saved[name] = { name = name, description = description, code = code, isEnabled = true }
			end,
			addRecords = function(changes)
				for name, fields in pairs(changes) do
					local record = table.ensureTable(recorded, name)
					for field, change in pairs(fields) do
						record[field] = (record[field] or 0) + change
					end
				end
			end,
		}
		scripts = Scripts.new(MY_TEAM, groups, library)
		scripts:connect(function(event)
			events[#events + 1] = event
		end)
	end)

	local function run(code, args, group)
		return scripts:run({ group = group or "army", name = "test", code = code, args = args })
	end

	local function tick(frames)
		for _ = 1, frames or 1 do
			frame = frame + 1
			scripts:tick(frame, 2)
		end
	end

	local function failure(code)
		local result, err = run(code)
		assert.is_nil(result)
		return err
	end

	it("gives orders for its own units, and waits between them", function()
		assert.are.same(
			{ group = "army", script = "test", state = "running" },
			run(
				[[
				give_orders({ command = "move", x = args.x, z = 1 })
				wait(1)
				give_orders({ { command = "stop", unit_ids = { 2, 99 } } })]],
				{ x = 5 }
			)
		)
		assert.are.same({ { command = "move", x = 5, z = 1, unit_ids = { 1, 2 } } }, given)
		tick(29)
		assert.are.equal(1, #given)
		tick(1)
		assert.are.same({ 2 }, given[2].unit_ids)
		assert.are.same({ { event = "script_ended", group = "army", script = "test" } }, events)
		assert.is_false(isScripted.army)
	end)

	it("pauses while all of its units are away", function()
		run("while #my_units() > 0 do wait(1) end")
		mine, isAway = {}, true
		tick(90)
		assert.are.equal(1, #scripts:list())
		mine, isAway = { 1 }, false
		tick(31)
		assert.are.equal(1, #scripts:list())
		mine = {}
		tick(31)
		assert.are.same({}, scripts:list())
	end)

	it("gives its last orders to units that come back", function()
		run([[
			give_orders({ command = "move", x = 1, z = 1 })
			give_orders({ command = "move", x = 2, z = 2, unit_ids = { 2 } })
			wait(1)
			give_orders({ command = "fight", x = 3, z = 3, queue = true })
			wait(1)
			give_orders({ command = "attack", x = 4, z = 4 })
			wait(1)]])
		mine = { 2 }
		tick(30)
		given = {}
		scripts:onReturned("army", { 1, 2 })
		assert.are.same({
			{ command = "move", x = 1, z = 1, unit_ids = { 1 } },
			{ command = "fight", x = 3, z = 3, queue = true, unit_ids = { 1 } },
			{ command = "move", x = 2, z = 2, unit_ids = { 2 } },
			{ command = "fight", x = 3, z = 3, queue = true, unit_ids = { 2 } },
		}, given)
		tick(30)
		given = {}
		scripts:onReturned("army", { 1 })
		scripts:onReturned("other", { 1 })
		assert.are.same({}, given)
	end)

	it("tells what is wrong, and in which line", function()
		assert.matches("script:2:", failure("local a = 1\nlocal b = = 2"))
		assert.matches("script:2: attempt to index", failure("local a\nlocal b = a.x"))
		assert.matches("script:1: get_unit: it takes a unit ID", failure("get_unit({ name = 9 })"))
		assert.matches("script:1: wait_for: there is no event dinner", failure('wait_for("dinner")'))
		assert.matches("no other group", failure('give_orders({ command = "stop", group = "b" })'))
		run("assert(get_unit({ unit_id = 9 }) == nil)") -- it may have died, which is no mistake
		run("wait(1)\nerror('late')")
		tick(30)
		assert.are.same(
			{ { event = "script_failed", group = "army", script = "test", error = "script:2: late" } },
			events
		)
		assert.are.same({}, scripts:list())
	end)

	it("stops scripts that would freeze the game", function()
		for _, code in ipairs({
			"while true do end",
			"local t = {} while true do t[#t + 1] = {} end",
			"local s = 'x' while true do s = s .. s end",
			"local function f() return f() end f()",
		}) do
			assert.matches("without wait", failure(code))
		end
	end)

	it("keeps scripts from everything else", function()
		for _, name in ipairs({
			"Spring",
			"VFS",
			"io",
			"os",
			"debug",
			"_G",
			"require",
			"loadstring",
			"getfenv",
			"setfenv",
			"getmetatable",
			"setmetatable",
			"pcall",
			"coroutine",
			"WG",
			"GG",
		}) do
			assert.matches("ended", run("assert(" .. name .. " == nil)").state)
		end
		assert.matches("'rep'", failure("local s = ('x'):rep(1e9)"))
		assert.matches("'gsub'", failure("local s = ('x'):gsub('x', 'y')"))
		assert.matches("Lua source text", failure("\27Lua"))
		run("math.floor = nil string.format = nil my_units()[1] = 77")
		assert.are.equal("x1", ("x%d"):format(math.floor(1.5)))
		assert.are.same({ 1, 2 }, mine)
	end)

	it("lets the game use all of a text's methods while a script waits for its answer", function()
		assert.is_truthy(run("assert(get_unit({ unit_id = 1 }).health == 'abcabc')"))
		failure("error('x')")
		assert.are.equal("xx", ("x"):rep(2))
	end)

	it("wakes a script for the event that it waits for", function()
		run([[
			local news = wait_for("under_attack", 60)
			tell(news.name)
			tell(tostring(wait_for("under_attack", 1)))]])
		scripts:onEvent({ event = "enemy_spotted", name = "armflash" })
		tick(5)
		assert.are.same({}, events)
		scripts:onEvent({ event = "under_attack", name = "armllt" })
		tick(1)
		assert.are.equal("armllt", events[1].text)
		tick(30)
		assert.are.equal("nil", events[2].text)
	end)

	it("goes on in the next frame after slow queries, and shares the time", function()
		secondsPerQuery = 0.0015
		run("while true do get_summary() end")
		run("while true do get_summary() end", nil, "b")
		milliseconds = 0
		tick(1)
		assert.are.equal(3, milliseconds) -- one query each, and the second passes the limit
		run("while true do get_summary() end", nil, "c")
		milliseconds = 0
		tick(3)
		assert.are.equal(9, milliseconds)
		assert.are.equal(3, #scripts:list())
	end)

	it("limits orders and messages", function()
		run([[while true do give_orders({ command = "stop" }) end]])
		assert.are.equal(100, #given)
		tick(29)
		assert.are.equal(100, #given)
		tick(1)
		assert.are.equal(200, #given)
		run("while true do tell('hi') wait(1) end")
		tick(600)
		assert.are.equal(5, #events)
		tick(1400)
		assert.are.equal(10, #events)
	end)

	it("says why orders failed", function()
		run([[give_orders({ command = "fly" }) wait(100)]])
		assert.are.equal("Unknown command: fly", scripts:list()[1].problem)
		mine = {}
		assert.is_nil(run([[give_orders({ command = "fly" }) wait(100)]]).problem)
	end)

	it("lists the enemies in sight, nearest first", function()
		run([[for _, e in ipairs(enemies_near(50, 0, 100)) do tell(e.unit_id .. (e.name or "?") .. e.distance) end]])
		assert.are.equal("50armmex0", events[1].text)
		assert.are.equal("60?10", events[2].text)
	end)

	it("replaces, stops and forgets scripts", function()
		run("while true do wait(1) tell('a') end")
		run("while true do wait(1) tell('b') end")
		tick(30)
		assert.are.equal("b", events[1].text)
		assert.are.same({ group = "army", state = "stopped" }, scripts:stop({ group = "army" }))
		tick(60)
		assert.are.equal(1, #events)
		assert.is_nil(scripts:stop({ group = "army" }))
		run("while true do wait(1) end")
		isScripted.army = nil -- the group was disbanded
		tick(60)
		assert.are.same({}, scripts:list())
		canScript = "no such group"
		assert.are.equal("no such group", failure("wait(1)"))
	end)

	it("keeps new scripts in the library, and runs those by name", function()
		scripts:run({
			group = "army",
			name = "go",
			description = "Goes",
			code = "tell(args.word)",
			args = { word = "a" },
		})
		assert.are.equal("Goes", saved.go.description)
		assert.are.equal("running", scripts:run({ group = "army", name = "go", args = { word = "b" } }) and "running")
		assert.are.equal("b", events[#events].text)
		failure("local = 1")
		assert.is_nil(saved.test) -- it does not even compile
		for name, message in pairs({ taken = "not yours", ["x" .. ("x"):rep(40)] = "40 characters" }) do
			assert.matches(message, select(2, scripts:run({ group = "army", name = name, code = "wait(1)" })))
		end
		assert.matches("no script nope", select(2, scripts:run({ group = "army", name = "nope" })))
		saved.go.isEnabled = false
		assert.matches("turned the script go off", select(2, scripts:run({ group = "army", name = "go" })))
	end)

	it("records how a script did", function()
		run("while true do wait(1) end")
		scripts:onKill(1, 50.5)
		scripts:onKill(99, 1000) -- not a unit of the script
		scripts:onLoss(2, 20)
		assert.are.same({}, recorded)
		tick(900)
		assert.are.same({ runs = 1, matches = 1, destroyed = 50, losses = 20 }, recorded.test)
		run("wait(1) error('x')")
		tick(30)
		scripts:onGameOver(true)
		assert.are.same({ runs = 2, matches = 1, failed = 1, won = 1, destroyed = 50, losses = 20 }, recorded.test)
	end)

	it("tells the client when the player stops a script", function()
		run("while true do wait(1) end")
		scripts:onStoppedByPlayer("nobody")
		assert.are.same({}, events)
		scripts:onStoppedByPlayer("army")
		assert.matches("player stopped it", events[1].problem)
		assert.are.same({}, scripts:list())
	end)
end)
