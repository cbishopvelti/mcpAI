local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local OWN_TEAM, RED, BLUE, OTHER_AI = 0, 1, 2, 3
local GAME_ID = "engine id"

describe("MCP Listener widget", function()
	local widget ---@type table<string, any>
	local bridge ---@type table what the panel reads
	local globals ---@type table<string, function> what the gadget calls
	local listener ---@type McpListenerCallbacks called as the clients would
	local sent ---@type table<integer, table[]> by client
	local closed ---@type table<integer, boolean>
	local removed ---@type boolean
	local players ---@type table<integer, { spectator: boolean }>
	local luaAIs ---@type table<integer, string>
	local chosenKeys ---@type table<integer, string> from the lobby add-on
	local ownInstructions ---@type table<integer, string> likewise
	local modOptions ---@type table<string, string>
	local engineAIs ---@type table<integer, string>
	local dead ---@type table<integer, boolean>
	local commands ---@type string[]
	local savedConfig ---@type table?
	local frame ---@type integer
	local readLessons ---@type table[]?

	local function start()
		widget, globals, sent, closed, removed, commands = {}, {}, {}, {}, false, {}
		local WG = {}
		local env = SpecEnv.new({
			widget = widget,
			WG = WG,
			widgetHandler = {
				RemoveWidget = function()
					removed = true
				end,
				RegisterGlobal = function(_, name, func)
					globals[name] = func
				end,
				DeregisterGlobal = function(_, name)
					globals[name] = nil
				end,
			},
			Game = { gameName = "BAR", mapName = "Map" },
			UnitDefs = {},
			includes = {
				["modules/mcp_bridge/lessons.lua"] = function()
					return function()
						return {
							GetForClients = function()
								return readLessons
							end,
							Change = function(params)
								if params.remove then
									return nil, "There is no lesson 9"
								end
								return { saved = { 1 } }
							end,
						}
					end
				end,
				["modules/mcp_bridge/listener.lua"] = {
					new = function(port, callbacks)
						listener = callbacks
						return {
							port = port,
							listening = true,
							update = function() end,
							shutdown = function() end,
							close = function(_, clientID)
								closed[clientID] = true
								callbacks.onClose(clientID)
							end,
							send = function(_, clientID, text)
								sent[clientID] = sent[clientID] or {}
								table.insert(sent[clientID], Json.decode(text))
							end,
						}
					end,
				},
			},
			Spring = {
				GetGameFrame = function()
					return frame
				end,
				IsGameOver = function()
					return false
				end,
				Echo = function() end,
				IsReplay = function()
					return false
				end,
				GetSpectatingState = function()
					return players[0].spectator
				end,
				AreTeamsAllied = function(a, b)
					return a % 2 == b % 2 -- BLUE is on the player's side
				end,
				GetLocalPlayerID = function()
					return 0
				end,
				GetLocalTeamID = function()
					return OWN_TEAM
				end,
				GetPlayerList = function()
					return table.sortedKeys(players)
				end,
				GetPlayerInfo = function(playerID)
					return "Chris", true, players[playerID].spectator, OWN_TEAM
				end,
				GetTeamList = function()
					return { OWN_TEAM, RED, BLUE, OTHER_AI }
				end,
				GetTeamLuaAI = function(teamID)
					return luaAIs[teamID] or ""
				end,
				GetAIInfo = function(teamID)
					return 0,
						"Name",
						0,
						engineAIs[teamID],
						"",
						{ mcp_client = chosenKeys[teamID], mcp_instructions = ownInstructions[teamID] }
				end,
				GetTeamInfo = function(teamID)
					return teamID,
						0,
						dead[teamID] or false,
						(luaAIs[teamID] or engineAIs[teamID]) ~= nil,
						"Cortex",
						teamID
				end,
				GetGameRulesParam = function(name)
					return ({ ainame_1 = "Red", ainame_2 = "Blue", GameID = GAME_ID })[name]
				end,
				GetModOptions = function()
					return modOptions
				end,
				GetConfigString = function(name, default)
					return name == "MCPAiInstructions1" and "Rush." or default
				end,
				GetConfigInt = function(_, default)
					return default
				end,
				SendCommands = function(command)
					commands[#commands + 1] = command
				end,
			},
		})
		SpecEnv.include(env, "modules/mcp_bridge/widgets/api_mcp_bridge.lua")
		if savedConfig then
			widget:SetConfigData(savedConfig)
		end
		widget:Initialize()
		bridge = WG.mcpBridge
	end

	---@return table seat the seat message that the client got
	---@return table welcome
	local function connect(clientID, previous, name, clientKey, ownTeam)
		local hello = {
			type = "hello",
			protocol = 2,
			name = name or "claude-code",
			previous = previous,
			client_key = clientKey,
			own_team = ownTeam,
		}
		listener.onLine(clientID, Json.encode(hello))
		local welcome, seat = sent[clientID][1], sent[clientID][2]
		sent[clientID] = {}
		return seat, welcome
	end

	local function request(clientID, method, params)
		listener.onLine(clientID, Json.encode({ type = "request", id = 7, method = method, params = params }))
		return table.remove(sent[clientID] or {})
	end

	before_each(function()
		players = { [0] = { spectator = false } }
		luaAIs, engineAIs = { [OTHER_AI] = "SimpleAI" }, { [RED] = "NullAI", [BLUE] = "NullAI" }
		dead, chosenKeys, modOptions, savedConfig = {}, {}, {}, nil
		ownInstructions = {}
		frame, readLessons = 0, nil
	end)

	it("warns of each AI over MCP that is not being played, and stops once it is", function()
		chosenKeys = { [RED] = "4827", [BLUE] = "1593" }
		engineAIs[OTHER_AI], luaAIs[OTHER_AI] = "NullAI", nil
		start()
		local function warnings()
			local list = {}
			for _, team in ipairs(bridge.GetTeams()) do
				list[team.teamID] = team.warning
			end
			return list
		end
		local function pass(seconds)
			for _ = 1, seconds do
				widget:Update(1)
			end
		end
		listener.onLine(
			1,
			Json.encode({ type = "hello", protocol = 2, name = "red", client_key = "4827", reports_activity = true })
		)
		pass(100)
		assert.same({}, warnings())
		frame = 1
		pass(35)
		assert.same({ [RED] = "silent", [BLUE] = "missing" }, warnings())
		local version = bridge.GetVersion()
		listener.onLine(1, Json.encode({ type = "activity", active = true }))
		dead[BLUE] = true
		pass(1)
		assert.same({}, warnings())
		assert.is_true(bridge.GetVersion() > version)
	end)

	it("runs with spectators, and stops once another player joins", function()
		players[1] = { spectator = true }
		start()
		assert.is_false(removed)
		players[1] = { spectator = false }
		widget:Update(1.5)
		assert.is_true(removed)
	end)

	it("does not start in a game with another player", function()
		players[1] = { spectator = false }
		start()
		assert.is_true(removed)
	end)

	describe("handing out teams", function()
		it("gives each client an Inactive AI, and leaves the player's own to the player", function()
			start()
			assert.same({
				type = "seat",
				team_id = RED,
				team_name = "Red",
				role = "ai",
				instructions = "Rush.",
				starting = true,
			}, (connect(1)))
			assert.equal(BLUE, connect(2).team_id)
			local seat = connect(3)
			assert.is_nil(seat.team_id)
			assert.is_string(seat.reason)
		end)

		it("gives the player's own team where there is no Inactive AI", function()
			luaAIs, engineAIs = {}, {}
			start()
			assert.equal(OWN_TEAM, connect(1).team_id)
			assert.is_nil(connect(2).team_id)
		end)

		it("counts teams with the lobby's Inactive AI in, but none with another AI", function()
			luaAIs, engineAIs = {}, { [RED] = "BARb", [BLUE] = "NullAI" }
			start()
			assert.equal(BLUE, connect(1).team_id)
			assert.is_nil(connect(2).team_id)
		end)

		it("has only the Inactive AIs when the player spectates", function()
			players[0].spectator = true
			start()
			local teams = bridge.GetTeams()
			assert.same({ RED, BLUE }, { teams[1].teamID, teams[2].teamID })
			assert.is_nil(teams[3])
		end)

		it("keeps a team for the client that was chosen for it in the lobby", function()
			chosenKeys = { [RED] = "abc" }
			start()
			assert.are.equal(BLUE, connect(1).team_id)
			assert.is_nil(connect(2, nil, "other", "def").team_id)
			assert.are.equal(RED, connect(3, nil, "chosen", "abc").team_id)
		end)

		it("gives the player's own team to a client that is to help the player, and no other", function()
			start()
			assert.are.equal(OWN_TEAM, connect(1, nil, "helper", nil, true).team_id)
			assert.is_nil(connect(2, nil, "helper", nil, true).team_id)
			assert.are.equal(RED, connect(3).team_id)
		end)

		it("keeps the player's team for the client that was chosen to help in the lobby", function()
			modOptions = { mcp_player_client = "abc" }
			start()
			assert.is_nil(connect(1, nil, "asks", "def", true).team_id)
			assert.are.equal(OWN_TEAM, connect(2, nil, "chosen", "abc").team_id)
			assert.are.equal(RED, connect(3).team_id)
		end)

		it("gives the player's team to nobody if the player wants so", function()
			modOptions = { mcp_player_client = "none" }
			luaAIs, engineAIs = {}, {}
			start()
			assert.is_nil(connect(1, nil, "asks", "abc", true).team_id)
			assert.is_nil(connect(2).team_id)
		end)

		it("tells the panel the codes from the lobby, and gives each team to whoever has its code", function()
			chosenKeys = { [RED] = "4827", [BLUE] = "9f3a5c7e9f3a5c7e" }
			modOptions = { mcp_player_client = "1605" }
			start()
			local codes = {}
			for _, team in ipairs(bridge.GetTeams()) do
				codes[team.teamID] = team.code
			end
			assert.are.same({ [OWN_TEAM] = "1605", [RED] = "4827" }, codes)
			assert.is_nil(connect(1).team_id)
			assert.are.equal(RED, connect(2, nil, "red", "4827").team_id)
			assert.are.equal(OWN_TEAM, connect(3, nil, "help", "1605").team_id)
		end)

		it("tells a client with a code why it has no team", function()
			modOptions = { mcp_player_client = "none" }
			luaAIs, engineAIs = {}, { [RED] = "BARb" }
			start()
			local reason = connect(1, nil, "late", "8483").reason
			assert.is_truthy(reason:find("started without the code 8483", 1, true))
			assert.is_nil(reason:find("panel", 1, true))
			assert.is_truthy(connect(2).reason:find("add an AI over MCP in the lobby", 1, true))

			engineAIs = { [RED] = "NullAI", [BLUE] = "NullAI" }
			chosenKeys = { [RED] = "4827", [BLUE] = "4828" }
			start()
			assert.are.equal(RED, connect(1, nil, "red", "4827").team_id)
			assert.is_truthy(connect(2, nil, "again", "4827").reason:find("Another chat already plays", 1, true))
			assert.is_truthy(connect(3, nil, "late", "8483").reason:find("a code that the", 1, true))
			assert.is_truthy(connect(4).reason:find("No team is free for you", 1, true))
			connect(5, nil, "blue", "4828")
			assert.is_nil(connect(6, nil, "later", "8484").reason:find("panel", 1, true))
		end)

		it("tells each client what it is for", function()
			chosenKeys = { [RED] = "4827", [BLUE] = "4828" }
			modOptions = { mcp_player_client = "1605" }
			ownInstructions = { [BLUE] = "Defend%21" }
			start()
			local red, blue = connect(1, nil, "red", "4827"), connect(2, nil, "blue", "4828")
			assert.are.same({ "ai", "Rush." }, { red.role, red.instructions })
			assert.are.same({ "ai", "Defend!" }, { blue.role, blue.instructions })
			local own = connect(3, nil, "help", "1605")
			assert.are.equal("helper", own.role)
			assert.is_truthy(own.instructions:find("carry out their orders", 1, true))
		end)

		it("shows no code where the player wants nobody", function()
			modOptions = { mcp_player_client = "none" }
			start()
			assert.is_nil(bridge.GetTeams()[1].code)
		end)

		it("offers no dead team", function()
			dead[RED] = true
			start()
			assert.equal(BLUE, connect(1).team_id)
		end)

		it("gives a client its earlier team back, but only from the same match", function()
			start()
			local _, welcome = connect(1, { game_id = "another", team_id = BLUE })
			assert.equal(RED, bridge.GetClients()[1].teamID)
			assert.equal(BLUE, connect(2, { game_id = welcome.game_id, team_id = BLUE }).team_id)
		end)

		it("still knows the match after a reload of LuaUI, and tells another match apart", function()
			start()
			local _, before = connect(1)
			savedConfig = widget:GetConfigData()
			start()
			local _, after = connect(1)
			assert.equal(before.game_id, after.game_id)

			savedConfig.engineMatchID = "another"
			start()
			_, after = connect(1)
			assert.are_not.equal(before.game_id, after.game_id)
		end)
	end)

	describe("greeting", function()
		it("turns away another protocol with a reason, and anything else without a word", function()
			start()
			listener.onLine(1, '{"type":"hello","protocol":1,"name":"old"}')
			assert.equal("rejected", sent[1][1].type)
			assert.is_true(closed[1])
			for clientID, line in pairs({ [2] = "POST / HTTP/1.1", [3] = '{"type":"request","id":1}', [4] = "[]" }) do
				listener.onLine(clientID, line)
				assert.is_nil(sent[clientID])
				assert.is_true(closed[clientID])
			end
			assert.same({}, bridge.GetClients())
		end)

		it("makes names unique and fit for the screen", function()
			start()
			connect(1, nil, "claude-code")
			connect(2, nil, "claude-code")
			connect(3, nil, "\255\1\2\3red\n")
			connect(4, nil, "\27")
			local names = {}
			for i, client in ipairs(bridge.GetClients()) do
				names[i] = client.name
			end
			assert.same({ "claude-code", "claude-code 2", "red", "MCP client" }, names)
		end)
	end)

	describe("requests", function()
		it("go to the gadget with the client's team, once", function()
			start()
			connect(1)
			connect(2)
			assert.is_nil(request(2, "get_unit", { unit_id = 5 }))
			local seats, taken = globals.McpTake()
			assert.equal(2, #seats)
			assert.same(
				{ { clientID = 2, teamID = BLUE, id = 7, method = "get_unit", params = { unit_id = 5 } } },
				taken
			)
			assert.same({}, (select(2, globals.McpTake())))
		end)

		it("fail without a team, or without a method", function()
			start()
			connect(1)
			assert.is_false(request(1, nil).ok)
			bridge.Assign(RED, nil)
			assert.is_false(request(1, "get_summary").ok)
			assert.same({}, (select(2, globals.McpTake())))
		end)
	end)

	it("gives clients the lessons with their team, and keeps new ones even without a team", function()
		readLessons = { { id = 1, text = "Scout." } }
		start()
		assert.same(readLessons, connect(1).lessons)
		assert.same({ saved = { 1 } }, request(1, "save_lessons", { add = { { text = "Raid." } } }).result)
		assert.equal("There is no lesson 9", request(1, "save_lessons", { remove = { 9 } }).error)
		assert.is_false(request(1, "save_lessons", "x").ok)
		bridge.Assign(RED, nil)
		assert.is_true(request(1, "save_lessons", { add = { { text = "Raid." } } }).ok)
	end)

	describe("set_game_speed", function()
		it("is for a client that plays alone, or that plays the player's team", function()
			start()
			connect(1)
			assert.is_false(request(1, "set_game_speed", { speed = 2 }).ok)
			bridge.Assign(OWN_TEAM, 1)
			assert.same({ requested = { speed = 2 } }, request(1, "set_game_speed", { speed = 2 }).result)
			assert.same({ "setspeed 2" }, commands)
			connect(2)
			assert.is_false(request(1, "set_game_speed", { speed = 3 }).ok)
		end)

		it("is open to the only client while the player spectates, within limits", function()
			players[0].spectator = true
			start()
			connect(1)
			assert.is_true(request(1, "set_game_speed", { paused = true }).ok)
			assert.is_false(request(1, "set_game_speed", { speed = 500 }).ok)
			assert.is_false(request(1, "set_game_speed", { paused = "yes" }).ok)
			assert.same({ "pause 1" }, commands)
		end)
	end)

	it("delivers an update only while the client still has the seat it was made for", function()
		start()
		connect(1)
		local seatID = globals.McpTake()[1].seatID
		globals.McpDeliver(1, { type = "update" }, seatID)
		assert.equal(1, #sent[1])
		bridge.Assign(BLUE, 1)
		sent[1] = {}
		globals.McpDeliver(1, { type = "update" }, seatID)
		globals.McpDeliver(1, { type = "response", id = 7 })
		assert.same({ { type = "response", id = 7 } }, sent[1])
		listener.onClose(1)
		globals.McpDeliver(1, { type = "response", id = 8 })
		assert.equal(1, #sent[1])
	end)

	it("tells the panel who plays what, and when that changes", function()
		start()
		local version = bridge.GetVersion()
		local function changed()
			local before = version
			version = bridge.GetVersion()
			return version ~= before
		end
		connect(1)
		assert.is_true(changed())
		assert.is_false(changed())
		assert.same({
			{ teamID = OWN_TEAM, name = "Chris", isOwn = true },
			{ teamID = RED, name = "Red", isOwn = false, clientID = 1 },
			{ teamID = BLUE, name = "Blue", isOwn = false },
		}, bridge.GetTeams())

		bridge.Assign(BLUE, 1)
		assert.is_true(changed())
		assert.same({ { clientID = 1, name = "claude-code", teamID = BLUE } }, bridge.GetClients())
		bridge.Assign(RED, 99)
		assert.is_false(changed())
		listener.onClose(1)
		assert.is_true(changed())
		assert.same({}, bridge.GetClients())
	end)

	it("shows the scripts of allies, not of enemies, and passes on which to stop", function()
		start()
		local version = bridge.GetVersion()
		local ally = { teamID = BLUE, group = "army", script = "raid", units = 2 }
		globals.McpShowScripts({ { teamID = RED, group = "army", script = "kite" }, ally })
		assert.same({ ally }, bridge.GetRunningScripts())
		assert.is_true(bridge.GetVersion() > version)
		version = bridge.GetVersion()
		globals.McpShowScripts({ { teamID = BLUE, group = "army", script = "raid", units = 1 } })
		assert.equal(version, bridge.GetVersion())
		bridge.StopScript(BLUE, "army")
		assert.same({ { teamID = BLUE, group = "army" } }, (select(3, globals.McpTake())))
		assert.same({}, (select(3, globals.McpTake())))
	end)
end)
