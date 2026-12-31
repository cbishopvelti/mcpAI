-- An add-on for the BAR lobby, which is a program of its own: `bar-mcp --install-lobby` copies this file there, along
-- with the files it includes. It gives the player and each AI over MCP a code of their own, with which one client takes
-- that place, and shows it on their rows. The lobby's "Choose AI" window gets a row for an AI over MCP. The match
-- reads the codes from the AIs' options and from a mod option.

local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "MCP AI List",
		desc = "Connects chats with Claude or other AIs over MCP to you and to AIs in a skirmish",
		author = "Chris",
		date = "December 2026",
		license = "GNU GPL, v2 or later",
		layer = 1002, -- after the lobby itself, which makes WG.Chobby
		enabled = true,
	}
end

-- the lobby of Zero-K has it only as a library
Json = Json or VFS.Include("libs/json.lua")

local ClientNames = VFS.Include("LuaMenu/mcp_bridge/client_names.lua", nil, VFS.RAW)
local ClientSetup = VFS.Include("LuaMenu/mcp_bridge/client_setup.lua", nil, VFS.RAW)
local Codes = VFS.Include("LuaMenu/mcp_bridge/codes.lua", nil, VFS.RAW)
local Instructions = VFS.Include("LuaMenu/mcp_bridge/instructions.lua", nil, VFS.RAW)
local OpenLessons = VFS.Include("LuaMenu/mcp_bridge/lessons.lua", nil, VFS.RAW)
local LessonsWindow = VFS.Include("LuaMenu/mcp_bridge/lessons_window.lua", nil, VFS.RAW)
local Listener = VFS.Include("LuaMenu/mcp_bridge/listener.lua", nil, VFS.RAW)
local Picks = VFS.Include("LuaMenu/mcp_bridge/picks.lua", nil, VFS.RAW)
local ScriptsWindow = VFS.Include("LuaMenu/mcp_bridge/scripts_window.lua", nil, VFS.RAW)
local TextArea = VFS.Include("LuaMenu/mcp_bridge/text_area.lua", nil, VFS.RAW)

local PROTOCOL = 2
local DEFAULT_PORT = 51235
local AI_NAME = "AI over MCP"
local ROW_ID = "mcp:any"
local SETTINGS_IMAGE = "LuaMenu/images/settings.png" -- the cog that the lobby has beside its own AIs
local SETTINGS_IMAGE_ZERO_K = "LuaMenu/widgets/chobby/images/settings.png"
local FIRST_POSITION = 0.5 -- in the lobby's order of AIs, where the first has 1
local SETUP_HELP = [[
Connect an AI over MCP

Copy the settings for your client. Claude starts the MCP server itself, and the server finds the game on port %d of this computer, so there is no address to enter.

The server needs uv, from docs.astral.sh/uv.]]
local DESKTOP_COPIED = [[
Copied. In Claude Desktop, open Settings > Developer > Edit Config, paste it into the file and save. If the file has text already, merge the two. Then quit Claude Desktop and open it again.

]]
local CODE_COPIED = [[
Copied. Run it in a terminal, then start a new Claude Code session.

]]
local NO_SERVER = "This copy of the add-on has no MCP server. Install it as a folder in games, from its source code."
local CODE_HELP = [[
1. Press "Copy message".
2. Open a chat in Claude, paste it there and press Enter:

"%s"

Each player or AI has its own code and its own chat. This window says when the chat has joined.]]
local CONNECTED = [[
"%s" is connected. You can start the match.

%s]]
local WAITING = "Waiting for a chat with this code..."
local NEXT_MATCH = [[
This one is not in the match that is running. Leave that match and press Start here. The chat gets its team then.]]
local IN_MATCH = "This one is in the match that is running, where a chat can still join with the code."
local WITHOUT_CODE = [[
%s is connected, but not with this code. Paste the message in that chat. If it takes no code, restart Claude Desktop first.]]
local HELPER_NEXT = "Claude says in the chat when it has started. Then tell it what to do."
local AI_NEXT = "If Claude has stopped waiting by then, tell it in the chat that the match has started."
local INSTRUCTIONS_HELP = [[
These tell the chat how to behave. It gets them when it joins, when the match starts, and when you change them before that.]]
local HELP_CAPTION = "AI help for me: a chat can command my own units"
local HELP_TEXT = [[
Your own row in the list of players then shows "AI help", with a code for the chat. The lobby remembers this for your next matches.]]
local HELP_TAB = "AI help"
local WRITE_CAPTION = "AIs may write new scripts during a match"
local WRITE_TOOLTIP =
	"A script commands a group of units at the speed of the game. Turned off, AIs can still run those in the list"
local SCRIPTS_TOOLTIP = "See, edit and turn off the scripts that AIs can run"
local LESSONS_TOOLTIP = "See, edit and turn off what AIs learned in earlier matches"
local MOD_OPTION = "mcp_player_client"
local SELECTOR_NAME = "mcpHelperSelector"
local CODE_BUTTON_NAME = "mcpCodeButton"
local PICKS_SECONDS = 0.5
local MAY_WRITE = "MCPNewScripts" -- engine setting that the match reads
local PLAYER_HELP = "MCPPlayerHelp" -- engine setting, 1 if a chat may help the player

---@class McpLobbyClient
---@field clientKey string
---@field name string
---@field lastSeat string? the message it got last

local listener ---@type McpListener
local clients = {} ---@type table<integer, McpLobbyClient> by connection
local lastUpdate ---@type userdata? an engine timer
local hasRow = setmetatable({}, { __mode = "k" }) ---@type table<table, boolean> by Choose AI window
local openedBy ---@type "SetAllyTeam"|"SetLobbyAndAllyTeam" what the lobby calls when it opens the Choose AI window
local originalSetAllyTeam ---@type function?
local helper ---@type McpHelper
local selector ---@type table? on the player's own row
local connectWindow ---@type McpConnectWindow? while it is open
local picksTimer = 0
local matchKeys = {} ---@type table<string, any> client keys that the last match started with
local optionsLobby ---@type table? the one whose options the lobby shows
local helpSwitch ---@type { window: table, isOn: boolean }? in the last window with options, until the player applies it
local originalLoadOptions ---@type function?
local originalShowOptions ---@type function?
local originalMakeScript ---@type function?
local originalStartFromString ---@type function?

---@return table lobby the one that holds the skirmish
local function getLobby()
	return WG.LibLobby.localLobby
end

---@return boolean
local function isZeroK()
	return openedBy == "SetLobbyAndAllyTeam"
end

---@return string classname of the buttons in lists
local function getButtonClass()
	return isZeroK() and "button_rounded" or "button_small"
end

---@return string
local function getGameTitle()
	return isZeroK() and "Zero-K" or "Beyond All Reason"
end

---@return string code that no team has
local function newCode()
	local isTaken = Picks.GetAis(getLobby()) ---@type table<string, any>
	for _, client in pairs(clients) do
		isTaken[client.clientKey] = true
	end
	if helper and helper.clientKey then
		isTaken[helper.clientKey] = true
	end
	return Codes.New(isTaken)
end

---The player can open the lobby during a match, and change what the next one will have.
---@return boolean
local function isMatchRunning()
	return Spring.GetGameName() ~= ""
end

local function onBattleAboutToStart()
	matchKeys = Picks.GetAis(getLobby())
	if helper.clientKey then
		matchKeys[helper.clientKey] = true
	end
	local modOptions = getLobby().modoptions
	if modOptions then
		-- set each time, because the lobby keeps them for its next match
		modOptions[MOD_OPTION] = Picks.GetModOption(helper)
	end
	-- the match listens on the same port
	if listener then
		listener:shutdown()
		listener = nil
	end
end

--------------------------------------------------------------------------------
-- Clients and their teams -----------------------------------------------------

---@return table<string, string> names by client key
local function getConnected()
	local names = {}
	for _, client in pairs(clients) do
		names[client.clientKey] = client.name
	end
	return names
end

---@param side integer?
---@return string?
local function getFaction(side)
	local Configuration = WG.Chobby.Configuration
	local data = side and Configuration.GetSideById and Configuration:GetSideById(side)
	return data and data.name
end

---@param clientKey string
---@return McpPick?
local function getPick(clientKey)
	local lobby = getLobby()
	local pick = Picks.Get(lobby, helper, clientKey, getFaction)
	if pick then
		local own = pick.role == "ai" and Picks.GetInstructions(lobby, pick.name) or nil
		pick.instructions = Instructions.Get(pick.role, own)
	end
	return pick
end

---@return string names of the clients without a team, or empty
local function getWaiting()
	local names = {}
	for _, client in pairs(clients) do
		if not getPick(client.clientKey) then
			names[#names + 1] = '"' .. client.name .. '"'
		end
	end
	table.sort(names)
	return table.concat(names, ", ")
end

---@return integer
local function getPort()
	return Spring.GetConfigInt("MCPBridgePort", DEFAULT_PORT)
end

---@param width integer
---@param height integer
---@param onClose fun()?
---@return table dialog
---@return fun() close
---@return fun() dismiss closes it without calling `onClose`
local function openDialog(width, height, onClose)
	local popup
	local dialog = WG.Chili.Window:New({
		x = 1020 - width / 2,
		y = 500 - height / 2,
		width = width,
		height = height,
		caption = "",
		resizable = false,
		draggable = false,
		parent = WG.Chobby.lobbyInterfaceHolder,
		classname = "main_window_small",
	})
	local function dismiss()
		dialog:Dispose()
		popup:ClosePopup()
	end
	local function close()
		dismiss()
		if onClose then
			onClose()
		end
	end
	popup = WG.Chobby.PriorityPopup(dialog, close)
	return dialog, close, dismiss
end

---@param dialog table
---@param x string
---@param width string
---@param caption string
---@param classname "action_button"|"option_button"|"negative_button"
---@param onClick fun(self: table)
local function addButton(dialog, x, width, caption, classname, onClick)
	WG.Chili.Button:New({
		x = x,
		width = width,
		bottom = 1,
		height = 70,
		caption = caption,
		objectOverrideFont = WG.Chobby.Configuration:GetFont(2),
		classname = classname,
		OnClick = { onClick },
		parent = dialog,
	})
end

---A setting to turn on or off, which the engine keeps.
---@param dialog table
---@param bottom integer
---@param setting string an engine setting, 1 for on and 0 for off
---@param default 0|1
---@param caption string
---@param tooltip string
local function addSwitch(dialog, bottom, setting, default, caption, tooltip)
	WG.Chili.Checkbox:New({
		x = 15,
		width = 490,
		bottom = bottom,
		height = 30,
		boxalign = "right",
		boxsize = 20,
		caption = caption,
		checked = Spring.GetConfigInt(setting, default) == 1,
		objectOverrideFont = WG.Chobby.Configuration:GetFont(2),
		tooltip = tooltip,
		OnChange = {
			function(_, isOn)
				Spring.SetConfigInt(setting, isOn and 1 or 0)
			end,
		},
		parent = dialog,
	})
end

---Gives the player's own row a code, or none while they have the help turned off.
local function resetHelper()
	helper = { clientKey = Spring.GetConfigInt(PLAYER_HELP, 0) == 1 and newCode() or nil }
end

---The library of scripts that AIs can run.
---@param onClose fun()?
local function showScripts(onClose)
	ScriptsWindow.Show({ openDialog = openDialog, addButton = addButton }, onClose)
end

---What AIs learned in earlier matches.
---@param onClose fun()?
local function showLessons(onClose)
	LessonsWindow.Show({ openDialog = openDialog, addButton = addButton }, isZeroK(), onClose)
end

---How to connect an AI, with the settings to copy.
---@param onClose fun()?
local function showSetup(onClose)
	local setup = ClientSetup.Get(getPort())
	local dialog, close, dismiss = openDialog(740, 465, onClose)
	local text = WG.Chili.TextBox:New({
		x = 15,
		right = 15,
		y = 15,
		bottom = 155,
		objectOverrideFont = WG.Chobby.Configuration:GetFont(2),
		text = setup and string.format(SETUP_HELP, getPort()) or NO_SERVER,
		parent = dialog,
	})
	addSwitch(dialog, 95, MAY_WRITE, 1, WRITE_CAPTION, WRITE_TOOLTIP)
	---@param show fun(onClose: fun())
	local function addWindow(right, caption, tooltip, show)
		WG.Chili.Button:New({
			right = right,
			width = 95,
			bottom = 80,
			height = 60,
			caption = caption,
			classname = "option_button",
			objectOverrideFont = WG.Chobby.Configuration:GetFont(2),
			tooltip = tooltip,
			OnClick = {
				function()
					dismiss()
					show(function()
						showSetup(onClose)
					end)
				end,
			},
			parent = dialog,
		})
	end
	addWindow(105, "Scripts", SCRIPTS_TOOLTIP, showScripts)
	addWindow(5, "Lessons", LESSONS_TOOLTIP, showLessons)
	if setup then
		addButton(dialog, "0%", "38%", "Copy for Claude Desktop", "action_button", function()
			Spring.SetClipboard(setup.desktop)
			text:SetText(DESKTOP_COPIED .. setup.desktop)
		end)
		addButton(dialog, "39%", "36%", "Copy for Claude Code", "action_button", function()
			Spring.SetClipboard(setup.code)
			text:SetText(CODE_COPIED .. setup.code)
		end)
	end
	addButton(dialog, "76%", "24%", onClose and "Back" or "Close", "negative_button", close)
end

--------------------------------------------------------------------------------
-- The window with the instructions for one chat -------------------------------

---@param aiName string
---@param text string
local function saveForAi(aiName, text)
	local isShared = text == "" or text == Instructions.Get("ai")
	Picks.SetInstructions(getLobby(), aiName, not isShared and Instructions.Encode(text) or nil)
end

---@param text string
local function saveForAllAis(text)
	Instructions.Save("ai", text)
	for _, aiName in ipairs(getLobby().battleAis) do
		if Picks.GetKey(getLobby(), aiName) then
			Picks.SetInstructions(getLobby(), aiName, nil)
		end
	end
end

---@param aiName string? nil for the player's own chat
---@param onClose fun()
local function showInstructions(aiName, onClose)
	local Chili, Configuration = WG.Chili, WG.Chobby.Configuration
	local role = aiName and "ai" or "helper"
	local dialog, close = openDialog(1000, 640, onClose)
	local function addText(y, height, font, text)
		Chili.TextBox:New({
			x = 15,
			right = 15,
			y = y,
			height = height,
			objectOverrideFont = Configuration:GetFont(font),
			text = text,
			parent = dialog,
		})
	end
	addText(15, 30, 3, "Instructions for " .. (aiName and "the chat that plays " .. aiName or "your own chat"))
	addText(50, 40, 1, INSTRUCTIONS_HELP)
	local area = TextArea.New({
		x = 10,
		right = 10,
		y = 95,
		bottom = 80,
		padding = { 8, 6, 6, 6 },
		objectOverrideFont = Configuration:GetFont(2),
		parent = dialog,
	})
	area:SetValue(Instructions.Get(role, aiName and Picks.GetInstructions(getLobby(), aiName) or nil))

	local function addSave(x, width, caption, save)
		addButton(dialog, x, width, caption, "action_button", function()
			save(area:GetValue():match("^%s*(.-)%s*$"))
			picksTimer = PICKS_SECONDS -- tell the clients at once
			close()
		end)
	end
	if aiName then
		addSave("0%", "24%", "Save for this AI", function(text)
			saveForAi(aiName, text)
		end)
		addSave("25%", "24%", "Save for all AIs", saveForAllAis)
	else
		addSave("0%", "24%", "Save", function(text)
			Instructions.Save("helper", text)
		end)
	end
	addButton(dialog, "50%", "24%", "Default text", "option_button", function()
		area:SetValue(Instructions.GetDefault(role))
	end)
	addButton(dialog, "76%", "24%", "Cancel", "negative_button", close)
end

--------------------------------------------------------------------------------
-- The window that connects a chat to one team ---------------------------------

---@class McpConnectWindow
---@field dialog table
---@field aiName string? nil for the player's own team
---@field shown string? what it shows, to tell when that changes
---@field close fun()

---@param aiName string? nil for the player's own team
---@return string? clientKey
local function getTeamKey(aiName)
	if aiName then
		return Picks.GetKey(getLobby(), aiName)
	end
	return helper.clientKey
end

---@param aiName string? nil for the player's own team
local function renewCode(aiName)
	if aiName then
		Picks.SetKey(getLobby(), aiName, newCode())
	else
		helper = { clientKey = newCode() }
	end
	picksTimer = PICKS_SECONDS -- tell the clients at once
end

local showConnect ---@type fun(aiName: string?)

local function fillConnectWindow()
	local window = connectWindow
	if not window then
		return
	end
	local clientKey = getTeamKey(window.aiName)
	if not clientKey then -- the AI has gone
		window.close()
		return
	end
	local clientName = getConnected()[clientKey]
	local waiting = getWaiting()
	local state = waiting ~= "" and WITHOUT_CODE:format(waiting) or WAITING
	if isMatchRunning() then
		state = matchKeys[clientKey] and IN_MATCH or NEXT_MATCH
	end
	local shown = table.concat({ clientKey, clientName or "", state }, "\n")
	if shown == window.shown then
		return
	end
	window.shown = shown

	local Chili, Configuration = WG.Chili, WG.Chobby.Configuration
	local dialog = window.dialog
	dialog:ClearChildren()
	local function addText(y, height, font, text)
		Chili.TextBox:New({
			x = 15,
			right = 15,
			y = y,
			height = height,
			objectOverrideFont = Configuration:GetFont(font),
			text = text,
			parent = dialog,
		})
	end
	---@param show fun(onClose: fun())
	local function addWindow(x, width, caption, show)
		addButton(dialog, x, width, caption, "option_button", function()
			local aiName = window.aiName
			window.close()
			show(function()
				showConnect(aiName)
			end)
		end)
	end
	local function editInstructions(onClose)
		showInstructions(window.aiName, onClose)
	end
	local role = window.aiName and "ai" or "helper"
	addText(15, 30, 3, "Connect a chat to " .. (window.aiName or "your own player"))
	if not clientName then
		local message = ClientSetup.GetMessage(clientKey, role, getGameTitle())
		addText(60, 40, 4, "Code: " .. clientKey)
		addText(110, 160, 2, CODE_HELP:format(message))
		addText(265, 60, 2, state)
		addButton(dialog, "0%", "20%", "Copy message", "action_button", function(self)
			Spring.SetClipboard(message)
			self:SetCaption("Copied")
		end)
		addWindow("21%", "17%", "Instructions", editInstructions)
		addWindow("39%", "12%", "Scripts", showScripts)
		addWindow("52%", "12%", "Lessons", showLessons)
		addWindow("65%", "20%", "First time? Set up", showSetup)
	else
		local nextStep = window.aiName and AI_NEXT or HELPER_NEXT
		addText(60, 200, 2, CONNECTED:format(clientName, nextStep))
		addWindow("32%", "19%", "Instructions", editInstructions)
		addWindow("52%", "16%", "Scripts", showScripts)
		addWindow("69%", "16%", "Lessons", showLessons)
		addButton(dialog, "0%", "31%", "Connect another chat", "option_button", function()
			renewCode(window.aiName)
			fillConnectWindow()
		end)
	end
	addButton(dialog, "86%", "14%", "Close", "negative_button", window.close)
end

showConnect = function(aiName)
	local dialog, close = openDialog(880, 400, function()
		connectWindow = nil
	end)
	connectWindow = { dialog = dialog, aiName = aiName, close = close }
	fillConnectWindow()
end

--------------------------------------------------------------------------------
-- The Choose AI window --------------------------------------------------------

---@param window table
local function addAi(window)
	local code = newCode()
	local lobby = getLobby()
	local isOld = {}
	for _, aiName in ipairs(lobby.battleAis) do
		isOld[aiName] = true
	end
	window:AddAi(AI_NAME, Picks.AI, nil, { mcp_client = code })
	window:HideWindow()
	for _, aiName in ipairs(lobby.battleAis) do
		-- the lobby of Zero-K drops the options
		if not isOld[aiName] and not Picks.GetKey(lobby, aiName) then
			Picks.SetKey(lobby, aiName, code)
		end
	end
	local aiName = Picks.GetAis(lobby)[code]
	if aiName then
		showConnect(aiName)
	end
end

---@param lobby table
---@return boolean
local function offersMcp(lobby)
	-- the bridge refuses matches with other players
	return lobby.name == "singleplayer" and VFS.HasArchive(ClientSetup.ARCHIVE)
end

local function newButton(x, width, tooltip, onClick)
	return WG.Chili.Button:New({
		x = x,
		y = 0,
		width = width,
		height = "100%",
		caption = "",
		classname = getButtonClass(),
		objectOverrideFont = WG.Chobby.Configuration:GetFont(3),
		tooltip = tooltip,
		OnClick = { onClick },
	})
end

---The button that opens the setup, as the lobby's own for the options of an AI.
---@param window table
local function newSetupButton(window)
	local tooltip = "Connect an AI over MCP, with settings to copy for Claude Desktop and Claude Code"
	local button = newButton("80%", "20%", tooltip, function()
		window:HideWindow()
		showSetup()
	end)
	WG.Chili.Image:New({
		x = "10%",
		y = "10%",
		width = "80%",
		height = "80%",
		file = isZeroK() and SETTINGS_IMAGE_ZERO_K or SETTINGS_IMAGE,
		parent = button,
	})
	return button
end

---@param window table
local function addRow(window)
	if hasRow[window] then
		return
	end
	hasRow[window] = true
	local original = window.ItemInFilter
	function window:ItemInFilter(rowID)
		return rowID == ROW_ID or original(self, rowID)
	end
	local order = WG.Chobby.Configuration.gameConfig.simpleAiOrder or {}
	order[ROW_ID] = FIRST_POSITION
	local tooltip = "A chat with Claude or another AI plays this one. You get a code, and the chat joins with it."
	local button = newButton(0, "80%", tooltip, function()
		addAi(window)
	end)
	button:SetCaption("AI over MCP, such as Claude")
	window:AddRow({ newSetupButton(window), button }, ROW_ID)
	window:UpdateFilters()
end

--------------------------------------------------------------------------------
-- The switch for the player's help, in the lobby's window with advanced options

---Makes the tabs narrower if one more has no room. Those of Zero-K fill the whole width.
---@param tabBar table
local function makeRoomForTab(tabBar)
	local width = math.floor(tabBar.clientWidth / (#tabBar.children + 1))
	if width >= tabBar.minItemWidth then
		return
	end
	tabBar.minItemWidth = width
	for _, item in ipairs(tabBar.children) do
		item:SetPos(nil, nil, width)
	end
end

---Adds a tab to the window that the lobby just opened.
local function addHelpTab()
	helpSwitch = nil
	local window = WG.Chobby.lobbyInterfaceHolder:GetChildByName("modoptionsSelectionWindow")
	local tabPanel
	for _, child in ipairs(window and window.children or {}) do
		if child.AddTab then
			tabPanel = child
		end
	end
	if not tabPanel then
		return
	end
	local Configuration = WG.Chobby.Configuration
	local pending = { window = window, isOn = Spring.GetConfigInt(PLAYER_HELP, 0) == 1 }
	helpSwitch = pending
	makeRoomForTab(tabPanel.tabBar)
	tabPanel:AddTab({
		name = "mcpHelp",
		caption = HELP_TAB,
		objectOverrideFont = Configuration:GetFont(2),
		children = {
			WG.Chili.Checkbox:New({
				x = 11,
				y = 10,
				width = 490,
				height = 30,
				boxalign = "right",
				boxsize = 20,
				caption = HELP_CAPTION,
				checked = pending.isOn,
				objectOverrideFont = Configuration:GetFont(2),
				OnChange = {
					function(_, isOn)
						pending.isOn = isOn
					end,
				},
			}),
			WG.Chili.TextBox:New({
				x = 11,
				y = 52,
				width = 600,
				objectOverrideFont = Configuration:GetFont(2),
				text = HELP_TEXT,
			}),
		},
	}, true)
end

---The lobby sets the options when the player presses Apply, just before it closes the window.
local function onSetModOptions()
	local applied = helpSwitch
	helpSwitch = nil
	if not applied or applied.window.disposed then -- canceled, and something else set the options
		return
	end
	if applied.isOn ~= (Spring.GetConfigInt(PLAYER_HELP, 0) == 1) then
		Spring.SetConfigInt(PLAYER_HELP, applied.isOn and 1 or 0)
		resetHelper()
		picksTimer = PICKS_SECONDS -- tell the clients at once
	end
end

local function watchOptions()
	local Panel = WG.ModoptionsPanel
	if not Panel then
		return
	end
	originalLoadOptions, originalShowOptions = Panel.LoadModoptions, Panel.ShowModoptions
	function Panel.LoadModoptions(gameName, lobby, ...)
		optionsLobby = lobby
		return originalLoadOptions(gameName, lobby, ...)
	end
	function Panel.ShowModoptions(...)
		originalShowOptions(...)
		if optionsLobby and offersMcp(optionsLobby) then
			addHelpTab()
		end
	end
	getLobby():AddListener("OnSetModOptions", onSetModOptions)
end

--------------------------------------------------------------------------------
-- The rows of the player and the AIs ------------------------------------------

local SELECTOR_ITEMS = { "Connect a chat...", "Nobody" }

---@param index integer in SELECTOR_ITEMS
local function choose(index)
	if index == 1 then
		if not helper.clientKey then
			renewCode()
		end
		showConnect()
	else
		helper = {}
	end
	picksTimer = PICKS_SECONDS -- tell the clients at once
end

---A row is a drop-down list itself, and takes every click before what stands on it.
---@param row table
---@param controlName string
local function passClicks(row, controlName)
	if row.mcpMouseDown then
		return
	end
	row.mcpMouseDown = row.MouseDown
	function row:MouseDown(x, y, ...)
		local control = self:GetChildByName(controlName)
		if control then
			local controlX, controlY = control:ParentToLocal(self:LocalToClient(x, y))
			if controlX >= 0 and controlY >= 0 and controlX <= control.width and controlY <= control.height then
				return control:MouseDown(controlX, controlY, ...)
			end
		end
		return self:mcpMouseDown(x, y, ...)
	end
end

local function updateSelector()
	local lobby = getLobby()
	local myName = lobby:GetMyUserName()
	local status = myName and lobby:GetUserBattleStatus(myName)
	local isOff = Spring.GetConfigInt(PLAYER_HELP, 0) == 0
	if isOff or not status or status.isSpectator or not WG.UserHandler then
		if selector then
			selector:Dispose()
			selector = nil
		end
		return
	end
	-- The lobby makes a row once, but clears it at times.
	local row = WG.UserHandler.GetSingleplayerUser(myName)
	if row and not row:GetChildByName(SELECTOR_NAME) then
		selector = WG.Chili.ComboBox:New({
			name = SELECTOR_NAME,
			right = 2,
			y = 0,
			width = 190,
			height = 22,
			caption = "",
			ignoreItemCaption = true,
			showSelection = false,
			selected = 0,
			items = SELECTOR_ITEMS,
			itemHeight = 30,
			maxDropDownHeight = 400,
			objectOverrideFont = WG.Chobby.Configuration:GetFont(1),
			tooltip = "The chat that commands your units together with you",
			OnSelect = {
				function(_, index)
					choose(index)
				end,
			},
			parent = row,
		})
		passClicks(row, SELECTOR_NAME)
	end
	if selector then
		local connectedName = helper.clientKey and getConnected()[helper.clientKey]
		local caption = "AI help: " .. (connectedName or helper.clientKey and "code " .. helper.clientKey or "nobody")
		if selector.caption ~= caption then
			selector:SetCaption(caption)
		end
	end
end

---Shows on the row of each AI over MCP which chat plays it, or the code for one.
local function updateCodeButtons()
	if not WG.UserHandler then
		return
	end
	for _, aiName in ipairs(getLobby().battleAis) do
		local clientKey = getTeamKey(aiName)
		local row = clientKey and WG.UserHandler.GetSingleplayerUser(aiName)
		if clientKey and row then
			local caption = getConnected()[clientKey] or "Code " .. clientKey
			local button = row:GetChildByName(CODE_BUTTON_NAME)
			if not button then
				button = WG.Chili.Button:New({
					name = CODE_BUTTON_NAME,
					right = 2,
					y = 0,
					width = 120,
					height = 22,
					padding = { 0, 0, 0, 0 },
					caption = caption,
					classname = getButtonClass(),
					objectOverrideFont = WG.Chobby.Configuration:GetFont(1),
					tooltip = "The chat that plays this AI, or the code with which one can join",
					OnMouseDown = { -- the row keeps a click from completing
						function()
							showConnect(aiName)
							return true
						end,
					},
					parent = row,
				})
				passClicks(row, CODE_BUTTON_NAME)
			elseif button.caption ~= caption then
				button:SetCaption(caption)
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Clients ---------------------------------------------------------------------

local function send(peerID, message)
	listener:send(peerID, Json.encode(message))
end

---@param client McpLobbyClient
---@return string
local function explain(client)
	local clientKey = client.clientKey
	return Picks.Explain(getPick(clientKey), Codes.IsCode(clientKey) and clientKey or nil)
end

---@param peerID integer
---@param client McpLobbyClient
local function sendSeat(peerID, client)
	local pick = offersMcp(getLobby()) and getPick(client.clientKey) or nil
	local seat = Json.encode({
		type = "seat",
		reason = explain(client),
		lobby = pick,
		lessons = pick and OpenLessons(isZeroK()).GetForClients(),
	})
	if seat ~= client.lastSeat then
		client.lastSeat = seat
		listener:send(peerID, seat)
	end
end

local function updatePicks()
	if offersMcp(getLobby()) then
		Picks.GiveCodes(getLobby(), newCode, Codes.IsCode)
		updateSelector()
		updateCodeButtons()
	end
	for peerID, client in pairs(clients) do
		sendSeat(peerID, client)
	end
	fillConnectWindow()
end

local function greet(peerID, hello)
	if hello.type ~= "hello" or type(hello.name) ~= "string" or type(hello.client_key) ~= "string" then
		listener:close(peerID)
		return
	elseif hello.protocol ~= PROTOCOL or not hello.client_key:find("^%w+$") then
		send(peerID, { type = "rejected", reason = "this lobby add-on speaks protocol " .. PROTOCOL })
		listener:close(peerID)
		return
	end
	local isTaken = {}
	for _, client in pairs(clients) do
		if client.clientKey == hello.client_key and Codes.IsCode(client.clientKey) then
			send(peerID, {
				type = "rejected",
				reason = ('"%s" has joined with the same code. Ask the player for a code of your own'):format(
					client.name
				),
			})
			listener:close(peerID)
			return
		end
		isTaken[client.name] = true
	end
	local client = { clientKey = hello.client_key, name = ClientNames.MakeUnique(hello.name, isTaken) }
	clients[peerID] = client
	send(peerID, { type = "welcome", protocol = PROTOCOL, game_id = "lobby", game = getGameTitle() .. " lobby" })
	sendSeat(peerID, client)
end

local function onLine(peerID, line)
	local decoded, message = pcall(Json.decode, line)
	if not decoded or type(message) ~= "table" then
		listener:close(peerID)
	elseif not clients[peerID] then
		greet(peerID, message)
	elseif message.type == "request" then
		local response = { type = "response", id = message.id, ok = false, error = explain(clients[peerID]) }
		if message.method == "save_lessons" and type(message.params) == "table" then
			-- the player may have left a match before the client had saved what it learned
			response.result, response.error = OpenLessons(isZeroK()).Change(message.params)
			response.ok = response.result ~= nil
		end
		send(peerID, response)
	end
end

local function onClose(peerID)
	clients[peerID] = nil
end

local function listen()
	-- the player can open the lobby during a match, which needs the port even while its bridge is still off
	if not listener and not isMatchRunning() then
		listener = Listener.new(getPort(), {
			onLine = onLine,
			onClose = onClose,
			onStatus = function()
				Spring.Echo("[MCP AI List] " .. (listener.problem or "listening on port " .. listener.port))
			end,
		})
	end
end

--------------------------------------------------------------------------------
-- Callins ---------------------------------------------------------------------

---Adds what the lobby of Zero-K leaves out.
---@param lobby table
---@param script table
local function completeScript(lobby, script)
	for key, ai in pairs(script) do
		if key:find("^ai%d+$") then
			local status = lobby:GetUserBattleStatus(ai.Name)
			ai.Options = status and status.aiOptions
		end
	end
	-- Zero-K keeps path finding from Lua code because it can break the synchronization between players, and here is one
	script.modoptions = Spring.Utilities.CopyTable(script.modoptions or {})
	script.modoptions.luapathrequest = 1
end

function widget:Initialize()
	if not WG.Chobby or not WG.Chobby.AiListWindow or not WG.LibLobby then
		Spring.Echo("[MCP AI List] this lobby has no Choose AI window that the add-on knows")
		widgetHandler:RemoveWidget(widget)
		return
	end
	resetHelper()
	-- The lobby calls this each time it opens the window, which it otherwise keeps.
	local AiListWindow = WG.Chobby.AiListWindow
	openedBy = AiListWindow.SetAllyTeam and "SetAllyTeam" or "SetLobbyAndAllyTeam"
	originalSetAllyTeam = AiListWindow[openedBy]
	AiListWindow[openedBy] = function(self, ...)
		originalSetAllyTeam(self, ...)
		if offersMcp(self.lobby) then
			listen()
			addRow(self)
		end
	end
	watchOptions()
	-- The engine loads the bridge on top of the game when the start script names it as a mutator.
	local localLobby = WG.LibLobby.localLobby
	originalMakeScript = localLobby.MakeScriptTXT
	function localLobby:MakeScriptTXT(script, ...)
		if script.gametype and VFS.HasArchive(ClientSetup.ARCHIVE) then
			script.mutator0 = ClientSetup.ARCHIVE
			if isZeroK() then
				completeScript(self, script)
			end
		end
		return originalMakeScript(self, script, ...)
	end
	originalStartFromString = localLobby.StartGameFromString
	function localLobby:StartGameFromString(script, ...) -- a scenario, or a saved game, which has its own mutator
		if script:lower():find("gametype%s*=") and VFS.HasArchive(ClientSetup.ARCHIVE) then
			script = script:gsub("(%[[Gg][Aa][Mm][Ee]%]%s*{)", "%1\nmutator0=" .. ClientSetup.ARCHIVE .. ";", 1)
		end
		return originalStartFromString(self, script, ...)
	end
	WG.LibLobby.localLobby:AddListener("OnBattleAboutToStart", onBattleAboutToStart)
	WG.LibLobby.lobby:AddListener("OnBattleAboutToStart", onBattleAboutToStart)
	listen()
end

function widget:Shutdown()
	if originalSetAllyTeam then
		WG.Chobby.AiListWindow[openedBy] = originalSetAllyTeam
		WG.LibLobby.localLobby.MakeScriptTXT = originalMakeScript
		WG.LibLobby.localLobby.StartGameFromString = originalStartFromString
		WG.LibLobby.localLobby:RemoveListener("OnBattleAboutToStart", onBattleAboutToStart)
		WG.LibLobby.lobby:RemoveListener("OnBattleAboutToStart", onBattleAboutToStart)
	end
	if originalShowOptions then
		WG.ModoptionsPanel.LoadModoptions = originalLoadOptions
		WG.ModoptionsPanel.ShowModoptions = originalShowOptions
		getLobby():RemoveListener("OnSetModOptions", onSetModOptions)
	end
	if selector then
		selector:Dispose()
	end
	if listener then
		listener:shutdown()
	end
end

function widget:ActivateGame()
	if listener then
		listener:shutdown()
		listener = nil
	end
end

function widget:ActivateMenu()
	listen()
end

function widget:Update()
	local now = Spring.GetTimer()
	local passed = lastUpdate and Spring.DiffTimers(now, lastUpdate) or 0
	lastUpdate = now
	if listener then
		listener:update(passed)
	elseif not isMatchRunning() then
		return
	end
	picksTimer = picksTimer + passed
	if picksTimer >= PICKS_SECONDS then
		picksTimer = 0
		updatePicks()
	end
end
