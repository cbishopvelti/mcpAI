local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("MCP AI List, the lobby add-on", function()
	local widget ---@type table<string, any>
	local listener ---@type McpListenerCallbacks? called as the clients would, nil while nobody listens
	local sent ---@type table<integer, table[]> by connection
	local lobby ---@type table the skirmish: Chris on the first team
	local window ---@type table the lobby's Choose AI window
	local rows ---@type table<string, table> buttons by row ID
	local selector ---@type table? on the player's row
	local cog ---@type table
	local codeButtons ---@type table<string, table> on the rows of AIs, by name
	local dialog ---@type table? the window that is open
	local optionsWindow ---@type table? the lobby's, with advanced options
	local optionsPanel ---@type table
	local area ---@type table the text box in the window for the instructions
	local clipboard ---@type string?
	local scriptsClosed ---@type fun() called as the window with the scripts would
	local lessonsClosed ---@type fun() likewise
	local settings = {} ---@type table<string, string>
	local lobbyListeners ---@type table<string, function>
	local gameName ---@type string empty in the menu
	local hasArchive ---@type boolean whether the engine finds the bridge

	local function newLobby()
		local statuses = { Chris = { allyNumber = 0, side = 0 } }
		local self = { name = "singleplayer", battleAis = {}, modoptions = {}, statuses = statuses }
		function self:RemoveListener() end
		function self:AddListener(event, func)
			lobbyListeners[event] = func
		end
		function self:GetMyUserName()
			return "Chris"
		end
		function self:GetMyBattleID()
			return 1
		end
		function self:GetBattle()
			return { gameName = "BAR", mapName = "Isthmus" }
		end
		function self:GetUserBattleStatus(name)
			return statuses[name]
		end
		function self:AddAi(name, shortName, allyNumber, version, options, status)
			table.insert(self.battleAis, name)
			local side = status and status.side
			statuses[name] = { aiLib = shortName, allyNumber = allyNumber, aiOptions = options, side = side }
		end
		function self:RemoveAi(name)
			table.removeFirst(self.battleAis, name)
			statuses[name] = nil
		end
		function self:MakeScriptTXT(script)
			return script
		end
		function self:StartGameFromString(script, gameType)
			return script, gameType
		end
		return self
	end

	before_each(function()
		widget, listener, sent, rows, lobbyListeners, gameName = {}, nil, {}, {}, {}, ""
		selector, dialog, clipboard, codeButtons = nil, nil, nil, {}
		settings = { MCPPlayerHelp = 1 }
		hasArchive = true
		lobby = newLobby()
		optionsWindow = nil
		optionsPanel = {
			LoadModoptions = function() end,
			ShowModoptions = function()
				optionsWindow = { shown = {}, children = { {} } }
				optionsWindow.children[2] = {
					tabBar = { clientWidth = 1000, minItemWidth = 120, children = {} },
					AddTab = function(_, tab)
						optionsWindow.shown = tab.children
					end,
				}
			end,
		}
		local AiListWindow = {
			SetAllyTeam = function(self, allyTeam)
				self.allyTeam = allyTeam
			end,
		}
		window = setmetatable({
			window = { visible = true },
			lobby = lobby,
			AddRow = function(_, buttons, rowID)
				rows[rowID] = buttons[#buttons]
				cog = buttons[1]
			end,
			AddAi = function(self, name, shortName, version, options)
				local number = self.lobby.statuses[name .. " (1)"] and 2 or 1
				self.lobby:AddAi(
					("%s (%d)"):format(name, number),
					shortName,
					self.allyTeam,
					version,
					options,
					{ side = 1 }
				)
			end,
			ItemInFilter = function()
				return true
			end,
			UpdateFilters = function() end,
			HideWindow = function() end,
		}, { __index = AiListWindow })
		local includedInstructions = {}
		local setCaption = function(self, caption)
			self.caption = caption
		end
		local function newControl(_, control)
			control.SetCaption = setCaption
			if control.name == "mcpCodeButton" then
				codeButtons[control.parent.user] = control
			elseif control.parent and control.parent.shown then
				table.insert(control.parent.shown, control)
			end
			return control
		end
		local env = SpecEnv.new({
			widget = widget,
			WG = {
				ModoptionsPanel = optionsPanel,
				Chobby = {
					AiListWindow = AiListWindow,
					lobbyInterfaceHolder = {
						GetChildByName = function()
							return optionsWindow
						end,
					},
					PriorityPopup = function()
						return { ClosePopup = function() end }
					end,
					Configuration = {
						gameConfig = {},
						GetFont = function() end,
						GetSideById = function(_, side)
							return { name = side == 0 and "Armada" or "Cortex" }
						end,
					},
				},
				Chili = {
					Image = { New = function() end },
					Button = { New = newControl },
					Checkbox = { New = newControl },
					TextBox = { New = newControl },
					Window = {
						New = function(_, window)
							window.shown = {}
							function window:ClearChildren()
								self.shown = {}
							end
							function window:Dispose()
								dialog = nil
							end
							dialog = window
							return window
						end,
					},
					ComboBox = {
						New = function(_, box)
							box.SetCaption = setCaption
							box.Dispose = function()
								selector = nil
							end
							selector = box
							return box
						end,
					},
				},
				UserHandler = {
					GetSingleplayerUser = function(name)
						return {
							user = name,
							GetChildByName = function()
								if name == "Chris" then
									return selector
								end
								return codeButtons[name]
							end,
						}
					end,
				},
				LibLobby = { localLobby = lobby, lobby = newLobby() },
			},
			includes = {
				["LuaMenu/mcp_bridge/client_names.lua"] = VFS.Include("modules/mcp_bridge/client_names.lua"),
				["LuaMenu/mcp_bridge/codes.lua"] = VFS.Include("modules/mcp_bridge/codes.lua"),
				["LuaMenu/mcp_bridge/client_setup.lua"] = {
					ARCHIVE = "MCP AI for Beyond All Reason",
					GetMessage = VFS.Include("modules/mcp_bridge/client_setup.lua").GetMessage,
					Get = function() end,
				},
				["LuaMenu/mcp_bridge/scripts_window.lua"] = {
					Show = function(_, onClose)
						scriptsClosed = onClose
					end,
				},
				["LuaMenu/mcp_bridge/lessons_window.lua"] = {
					Show = function(_, _, onClose)
						lessonsClosed = onClose
					end,
				},
				["LuaMenu/mcp_bridge/lessons.lua"] = function()
					return function()
						return {
							GetForClients = function()
								return { { id = 1, text = "Scout." } }
							end,
							Change = function(params)
								return { saved = params.add }
							end,
						}
					end
				end,
				["LuaMenu/mcp_bridge/text_area.lua"] = {
					New = function()
						local text = ""
						area = {
							GetValue = function()
								return text
							end,
							SetValue = function(_, newText)
								text = newText
							end,
						}
						return area
					end,
				},
				["LuaMenu/mcp_bridge/instructions.lua"] = includedInstructions,
				["LuaMenu/mcp_bridge/picks.lua"] = VFS.Include("modules/mcp_bridge/lobby/picks.lua"),
				["LuaMenu/mcp_bridge/listener.lua"] = {
					new = function(_, callbacks)
						listener = callbacks
						return {
							update = function() end,
							send = function(_, peerID, text)
								sent[peerID] = sent[peerID] or {}
								table.insert(sent[peerID], Json.decode(text))
							end,
							close = function(_, peerID)
								callbacks.onClose(peerID)
							end,
							shutdown = function()
								listener = nil
							end,
						}
					end,
				},
			},
			Spring = {
				Utilities = { CopyTable = table.shallowCopy },
				GetConfigString = function(name, default)
					return settings[name] or default
				end,
				SetConfigString = function(name, value)
					settings[name] = value
				end,
				GetConfigInt = function(name, default)
					return settings[name] or default
				end,
				SetConfigInt = function(name, value)
					settings[name] = value
				end,
				SetClipboard = function(text)
					clipboard = text
				end,
				GetGameName = function()
					return gameName
				end,
				GetTimer = function()
					return 0
				end,
				DiffTimers = function()
					return 1
				end,
			},
		})
		local instructions = SpecEnv.include(env, "modules/mcp_bridge/instructions.lua")
		for name, value in pairs(instructions) do
			includedInstructions[name] = value
		end
		env.VFS.HasArchive = function(name)
			return hasArchive and name == "MCP AI for Beyond All Reason"
		end
		SpecEnv.include(env, "modules/mcp_bridge/lobby/gui_mcp_ai_list.lua")
		widget:Initialize()
		widget:Update() -- the first has no time to measure from
	end)

	local function connect(peerID, name, clientKey, ownTeam)
		local hello = { type = "hello", protocol = 2, name = name, client_key = clientKey, own_team = ownTeam }
		listener.onLine(peerID, Json.encode(hello))
	end

	local function openAiList(allyTeam)
		window:SetAllyTeam(allyTeam)
	end

	local function click(rowID)
		local button = rows[rowID]
		button.OnClick[1](button)
	end

	---@return table[] messages that the client got since the last call
	local function read(peerID)
		widget:Update()
		local messages = sent[peerID] or {}
		sent[peerID] = {}
		return messages
	end

	local function choose(item)
		widget:Update()
		selector.OnSelect[1](selector, table.getKeyOf(selector.items, item))
		widget:Update()
	end

	---@return string? code on the player's row
	local function getOwnCode()
		widget:Update()
		return selector.caption:match("^AI help: code (%w+)$")
	end

	---@return string? code on the row of the AI
	local function getCode(aiName)
		widget:Update()
		return codeButtons[aiName].caption:match("^Code (%w+)$")
	end

	---@return string text of the open window
	local function readDialog()
		widget:Update()
		local texts = {}
		for _, control in ipairs(dialog.shown) do
			texts[#texts + 1] = control.text or control.caption
		end
		return table.concat(texts, "\n")
	end

	---@param caption string
	---@param isOn boolean? for a switch
	local function press(caption, isOn)
		for _, button in ipairs(dialog.shown) do
			if button.caption == caption then
				(button.OnChange or button.OnClick)[1](button, isOn)
				return
			end
		end
		error("no button " .. caption)
	end

	describe("a code", function()
		it("connects a chat to the player, from a window that says when it has joined", function()
			choose("Connect a chat...")
			local code = getOwnCode()
			assert.are.equal(4, #code)
			assert.is_truthy(readDialog():find("Waiting for a chat", 1, true))
			press("Copy message")
			assert.is_truthy(clipboard:find(code, 1, true))

			connect(1, "red", code)
			assert.is_truthy(readDialog():find('"red" is connected', 1, true))
			assert.are.equal("AI help: red", selector.caption)
			assert.are.equal("helper", read(1)[2].lobby.role)
			lobbyListeners.OnBattleAboutToStart()
			assert.are.equal(code, lobby.modoptions.mcp_player_client)
		end)

		it("connects a chat to an AI, which shows who plays it", function()
			openAiList(1)
			click("mcp:any")
			local code = getCode("AI over MCP (1)")
			assert.is_truthy(readDialog():find("Code: " .. code, 1, true))
			assert.are_not.equal(getOwnCode(), code)
			connect(1, "red", code)
			assert.are.equal("AI over MCP (1)", read(1)[2].lobby.name)
			assert.are.equal("red", codeButtons["AI over MCP (1)"].caption)
			assert.are.equal(code, lobby.statuses["AI over MCP (1)"].aiOptions.mcp_client)
		end)

		it("is different for two AIs on one team", function()
			openAiList(1)
			click("mcp:any")
			click("mcp:any")
			local first, second = getCode("AI over MCP (1)"), getCode("AI over MCP (2)")
			assert.are_not.equal(first, second)
			connect(1, "red", first)
			connect(2, "blue", second)
			assert.are.equal("AI over MCP (1)", read(1)[2].lobby.name)
			assert.are.equal("AI over MCP (2)", read(2)[2].lobby.name)
		end)

		it("is for one chat", function()
			local code = getOwnCode()
			connect(1, "red", code)
			connect(2, "blue", code)
			assert.are.equal("rejected", sent[2][1].type)
			listener.onClose(1)
			connect(3, "blue", code)
			assert.are.equal("helper", read(3)[2].lobby.role)
		end)

		it("ends when the player wants another chat, or nobody", function()
			local code = getOwnCode()
			connect(1, "red", code)
			read(1)
			choose("Connect a chat...")
			press("Connect another chat")
			assert.are_not.equal(code, getOwnCode())
			local seat = read(1)[1]
			assert.is_nil(seat.lobby)
			assert.is_truthy(seat.reason:find("No player or AI in the lobby has the code " .. code, 1, true))
			assert.is_truthy(seat.reason:find("load a saved game", 1, true))
			choose("Nobody")
			assert.are.equal("AI help: nobody", selector.caption)
		end)

		it("comes to an AI from a preset of the time when the game had its own for this", function()
			lobby:AddAi("MCPAI (1)", "MCPAI", 1)
			lobby:AddAi("SimpleAI (1)", "SimpleAI", 1)
			lobby:AddAi("Inactive AI (1)", "NullAI", 1)
			assert.are.equal(4, #getCode("MCPAI (1)"))
			assert.are.equal("NullAI", lobby.statuses["MCPAI (1)"].aiLib)
			assert.is_nil(codeButtons["Inactive AI (1)"])
			assert.is_nil(codeButtons["SimpleAI (1)"])
		end)
	end)

	it("opens the scripts from the window of a player or AI, with and without a chat, and goes back there", function()
		local function openScripts(caption)
			press("Scripts")
			assert.is_nil(dialog)
			scriptsClosed()
			assert.is_truthy(readDialog():find(caption, 1, true))
			press("Lessons")
			assert.is_nil(dialog)
			lessonsClosed()
			assert.is_truthy(readDialog():find(caption, 1, true))
		end
		choose("Connect a chat...")
		openScripts("Connect a chat to your own player")
		press("Close")

		openAiList(1)
		click("mcp:any")
		openScripts("Connect a chat to AI over MCP (1)")
		connect(1, "red", getCode("AI over MCP (1)"))
		readDialog()
		openScripts('"red" is connected')
	end)

	describe("the instructions", function()
		---Opens the window of a player or AI, and replaces the text.
		local function write(open, text, button)
			open()
			press("Instructions")
			area:SetValue(text)
			press(button)
		end

		local function getInstructions(peerID)
			local messages = read(peerID)
			return messages[#messages].lobby.instructions
		end

		local function openAi(number)
			return function()
				widget:Update()
				codeButtons[("AI over MCP (%d)"):format(number)].OnMouseDown[1]()
			end
		end

		it("are the player's to edit for their own chat, which hears of it", function()
			connect(1, "red", getOwnCode())
			assert.is_truthy(getInstructions(1):find("carry out their orders", 1, true))
			write(function()
				choose("Connect a chat...")
			end, "Only scout.", "Save")
			assert.are.equal("Only scout.", getInstructions(1))
			assert.is_truthy(readDialog():find("Connect a chat to your own player", 1, true))
			press("Instructions")
			assert.are.equal("Only scout.", area:GetValue())
			press("Default text")
			assert.is_truthy(area:GetValue():find("carry out their orders", 1, true))
			press("Cancel")
			assert.are.same({}, read(1))
		end)

		it("can differ for each AI, or be the same for all", function()
			openAiList(1)
			click("mcp:any")
			click("mcp:any")
			connect(1, "red", getCode("AI over MCP (1)"))
			connect(2, "blue", getCode("AI over MCP (2)"))
			read(1)
			read(2)
			write(openAi(1), " Rush.\n\nThen defend.\n", "Save for this AI")
			assert.are.equal("Rush.\n\nThen defend.", getInstructions(1))
			assert.are.same({}, read(2))
			write(openAi(2), "Turtle.", "Save for all AIs")
			assert.are.equal("Turtle.", getInstructions(1))
			assert.are.equal("Turtle.", getInstructions(2))
		end)

		it("stay with an AI that gets another chat, and with its clones", function()
			openAiList(1)
			click("mcp:any")
			write(openAi(1), "Rush.", "Save for this AI")
			local first = lobby.statuses["AI over MCP (1)"]
			connect(1, "red", first.aiOptions.mcp_client)
			openAi(1)()
			press("Connect another chat")
			lobby:AddAi("AI over MCP (3)", "NullAI", 1, nil, lobby.statuses["AI over MCP (1)"].aiOptions, { side = 1 })
			widget:Update()
			connect(2, "blue", getCode("AI over MCP (1)"))
			connect(3, "green", getCode("AI over MCP (2)"))
			assert.are.equal("Rush.", getInstructions(2))
			assert.are.equal("Rush.", getInstructions(3))
		end)
	end)

	it("tells a client that there is no team yet, once", function()
		connect(1, "claude-code", "abc")
		local messages = read(1)
		assert.are.equal("welcome", messages[1].type)
		assert.are.equal("seat", messages[2].type)
		assert.is_nil(messages[2].team_id)
		assert.is_nil(messages[2].lobby)
		assert.are.same({}, read(1))
	end)

	it("gives the lessons with a team, and keeps new ones of any client", function()
		openAiList(1)
		click("mcp:any")
		connect(1, "red", getCode("AI over MCP (1)"))
		connect(2, "claude-code", "abc")
		assert.are.same({ { id = 1, text = "Scout." } }, read(1)[2].lessons)
		assert.is_nil(read(2)[2].lessons)
		listener.onLine(2, '{"type":"request","id":4,"method":"save_lessons","params":{"add":[{"text":"Raid."}]}}')
		local answer = read(2)[1]
		assert.is_true(answer.ok)
		assert.are.same({ saved = { { text = "Raid." } } }, answer.result)
	end)

	it("offers one AI over MCP in the list, and always with a code, whoever is connected", function()
		connect(1, "Claude", "abc")
		openAiList(1)
		openAiList(1)
		assert.are.same({ "mcp:any" }, table.sortedKeys(rows))
		assert.is_true(window:ItemInFilter("mcp:any"))
		assert.is_true(window:ItemInFilter("SimpleAI"))
		click("mcp:any")
		local text = readDialog()
		assert.is_truthy(text:find("Code: " .. getCode("AI over MCP (1)"), 1, true))
		assert.is_truthy(text:find('"Claude" is connected, but not with this code', 1, true))
		listener.onClose(1)
		assert.is_truthy(readDialog():find("Waiting for a chat", 1, true))
	end)

	it("tells a client when it gets an AI, and when that is moved and removed", function()
		openAiList(1)
		click("mcp:any")
		connect(1, "red", getCode("AI over MCP (1)"))
		local seat = read(1)[2]
		assert.is_truthy(seat.lobby.instructions:find("play to win", 1, true))
		seat.lobby.instructions = nil
		assert.is_truthy(seat.reason:find('to play as "AI over MCP (1)", on Team 2', 1, true))
		assert.are.same({
			role = "ai",
			name = "AI over MCP (1)",
			team = 2,
			faction = "Cortex",
			map = "Isthmus",
			players = {
				{ name = "Chris", team = 1, faction = "Armada", is_ai = false },
				{ name = "AI over MCP (1)", team = 2, faction = "Cortex", is_ai = true },
			},
		}, seat.lobby)

		lobby.statuses["AI over MCP (1)"].allyNumber = 0
		assert.are.equal(1, read(1)[1].lobby.team)
		lobby:RemoveAi("AI over MCP (1)")
		assert.is_nil(read(1)[1].lobby)
	end)

	it("gives a new code to an AI from a preset that was picked by name", function()
		lobby:AddAi("red (1)", "MCPAI", 1, nil, { mcp_client = "9f3a5c7e9f3a5c7e" })
		assert.are.equal(4, #getCode("red (1)"))
	end)

	describe("the selector on the player's row", function()
		it("leaves the player to nobody if they want so, until they connect a chat", function()
			choose("Nobody")
			assert.are.equal("AI help: nobody", selector.caption)
			connect(1, "blue", "def", true) -- asks to help
			assert.is_nil(read(1)[2].lobby)
			lobbyListeners.OnBattleAboutToStart()
			assert.are.equal("none", lobby.modoptions.mcp_player_client)
			widget:ActivateMenu()
			choose("Connect a chat...")
			assert.are.equal(4, #getOwnCode())
		end)

		it("is gone while the player spectates, who then has no team to share", function()
			connect(1, "red", getOwnCode())
			lobby.statuses.Chris.isSpectator = true
			read(1)
			assert.is_nil(selector)
			lobby.statuses.Chris.isSpectator = false
			assert.are.equal("helper", read(1)[1].lobby.role)
		end)
	end)

	describe("AI help for the player", function()
		local function openOptions()
			optionsPanel.LoadModoptions("BAR", lobby)
			optionsPanel.ShowModoptions()
		end

		---@param isOn boolean
		local function tick(isOn)
			optionsWindow.shown[1].OnChange[1](optionsWindow.shown[1], isOn)
		end

		---@param isApplied boolean
		local function closeOptions(isApplied)
			if isApplied then
				lobbyListeners.OnSetModOptions()
			end
			optionsWindow.disposed = true
			widget:Update()
		end

		---@param isOn boolean
		local function switchHelp(isOn)
			openOptions()
			tick(isOn)
			closeOptions(true)
		end

		it("is off until the player turns it on", function()
			settings.MCPPlayerHelp = nil
			widget:Initialize()
			selector = nil
			connect(1, "red", "abc", true) -- asks to help
			assert.is_nil(read(1)[2].lobby)
			assert.is_nil(selector)
			lobbyListeners.OnBattleAboutToStart()
			assert.are.equal("none", lobby.modoptions.mcp_player_client)
		end)

		it("goes with its chat when turned off, and comes back with another code", function()
			local code = getOwnCode()
			connect(1, "red", code)
			assert.are.equal("helper", read(1)[2].lobby.role)
			switchHelp(false)
			assert.are.equal(0, settings.MCPPlayerHelp)
			assert.is_nil(selector)
			assert.is_nil(read(1)[1].lobby)
			switchHelp(true)
			assert.are.equal(1, settings.MCPPlayerHelp)
			assert.are.equal(4, #getOwnCode())
			assert.are_not.equal(code, getOwnCode())
		end)

		it("stays as it was when the advanced options are canceled, or applied without a change to it", function()
			local code = getOwnCode()
			openOptions()
			assert.is_true(optionsWindow.shown[1].checked)
			tick(false)
			closeOptions(false)
			lobbyListeners.OnSetModOptions() -- as a preset does
			assert.are.equal(1, settings.MCPPlayerHelp)
			openOptions()
			closeOptions(true)
			assert.are.equal(code, getOwnCode())
		end)

		it("is not in the advanced options of a battle with other players", function()
			lobby.name = "teiserver"
			openOptions()
			assert.are.same({}, optionsWindow.shown)
		end)

		it("opens the scripts from the setup, and goes back there", function()
			openAiList(1)
			cog.OnClick[1](cog)
			press("AIs may write new scripts during a match", false)
			assert.are.equal(0, settings.MCPNewScripts)
			press("Scripts")
			assert.is_nil(dialog)
			scriptsClosed()
			press("Close")
			assert.is_nil(dialog)
		end)
	end)

	it("lists nothing in a lobby with other players", function()
		lobby.name = "teiserver"
		openAiList(1)
		widget:Update()
		assert.are.same({}, rows)
		assert.is_nil(selector)
	end)

	it("has the engine load the bridge with a match, but not with a replay", function()
		assert.are.same(
			{ gametype = "BAR", mutator0 = "MCP AI for Beyond All Reason" },
			lobby:MakeScriptTXT({ gametype = "BAR" })
		)
		assert.are.same({ demofile = "a.sdfz" }, lobby:MakeScriptTXT({ demofile = "a.sdfz" }))
	end)

	it("has the engine load the bridge with a scenario, but leaves saved games as they are", function()
		local script, gameType = lobby:StartGameFromString("[GAME]\n{\n\tGameType = BAR;\n}", "scenario")
		assert.are.equal("[GAME]\n{\nmutator0=MCP AI for Beyond All Reason;\n\tGameType = BAR;\n}", script)
		assert.are.equal("scenario", gameType)
		assert.are.equal("[GAME]{SaveFile=a.ssf;}", (lobby:StartGameFromString("[GAME]{SaveFile=a.ssf;}")))
	end)

	it("works with the lobby of Zero-K, which opens the window by another call and leaves options out", function()
		widget:Shutdown()
		local AiListWindow = getmetatable(window).__index
		AiListWindow.SetLobbyAndAllyTeam, AiListWindow.SetAllyTeam = AiListWindow.SetAllyTeam, nil
		widget:Initialize()
		window:SetLobbyAndAllyTeam(1)
		assert.is_truthy(next(rows))
		lobby:AddAi("AI over MCP (1)", "NullAI", 1, nil, { mcp_client = "1234" })
		local modOptions = { shuffle = "off" }
		local script =
			lobby:MakeScriptTXT({ gametype = "ZK", ai0 = { Name = "AI over MCP (1)" }, modoptions = modOptions })
		assert.are.equal("MCP AI for Beyond All Reason", script.mutator0)
		assert.are.same({ mcp_client = "1234" }, script.ai0.Options)
		assert.are.same({ shuffle = "off", luapathrequest = 1 }, script.modoptions)
		assert.are.same({ shuffle = "off" }, modOptions)
	end)

	it("offers nothing without the bridge, and leaves matches as they are", function()
		hasArchive = false
		openAiList(1)
		assert.are.same({}, rows)
		assert.are.same({ gametype = "BAR" }, lobby:MakeScriptTXT({ gametype = "BAR" }))
	end)

	it("says during a match which codes are for the next one, and gives codes to what the player adds", function()
		openAiList(1)
		click("mcp:any")
		lobbyListeners.OnBattleAboutToStart()
		gameName = "BAR"
		assert.is_truthy(readDialog():find("is in the match that is running", 1, true))
		openAiList(1)
		click("mcp:any")
		assert.are.equal(4, #getCode("AI over MCP (2)"))
		assert.is_truthy(readDialog():find("is not in the match that is running", 1, true))
		gameName = ""
		widget:ActivateMenu()
		assert.is_truthy(readDialog():find("Waiting for a chat", 1, true))
	end)

	it("leaves the port to the match", function()
		lobbyListeners.OnBattleAboutToStart()
		assert.is_nil(listener)
		gameName = "BAR"
		openAiList(1)
		assert.is_nil(listener)
		gameName = ""
		widget:ActivateMenu()
		assert.is_not_nil(listener)
	end)
end)
