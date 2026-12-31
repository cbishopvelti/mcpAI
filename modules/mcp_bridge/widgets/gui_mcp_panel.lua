local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "MCP Panel",
		desc = "Shows which AI connected over MCP plays which team, and lets you change it. Hidden while MCP Listener is off",
		author = "Chris",
		date = "December 2026",
		license = "GNU GPL, v2 or later",
		layer = -10,
		enabled = true,
	}
end

local ClientSetup = require("modules/mcp_bridge/client_setup")
local FittedText = require("luaui/Include/keybind_text")

---@class McpPanelTeam
---@field teamID integer
---@field name string
---@field isOwn boolean
---@field clientID integer?
---@field code string? with which a client gets the team
---@field warning McpWarning? why the AI is not being played

---@class McpPanelClient
---@field clientID integer
---@field name string
---@field teamID integer?

---@class McpPanelRect
---@field left number
---@field bottom number
---@field right number
---@field top number

---@class McpPanelRow
---@field team McpPanelTeam
---@field area McpPanelRect
---@field selector McpPanelRect

---@class McpPanelButton
---@field text string
---@field area McpPanelRect
---@field act fun()

---@class McpPanelOption
---@field client McpPanelClient? nil frees the team
---@field area McpPanelRect

local mathFloor = math.floor
local mathMax = math.max
local mathMin = math.min
local isInRect = math.isInRect

local MAY_WRITE_SETTING = "MCPNewScripts" -- read by the gadget
local MAX_SHOWN_SCRIPTS = 10
local BLUR_NAME = "mcppanel"
local WARNING_SOUND = "sounds/ui/warning1.wav"
local CLICK_SOUND = "LuaUI/Sounds/buildbar_waypoint.wav"
local ROW_HEIGHT = 0.024 -- of the view height at ui_scale 1, as is the width
local PANEL_WIDTH = 0.32
local FONT_SIZE = 0.56 -- of the row height
local SELECTOR_WIDTH = 0.5 -- of the panel width
local ARROW_ROOM = 1.1 -- of the row height: the end of a selector, where its arrow is
local DIM_TEXT = "\255\170\170\170"
local WARNING_TEXT = "\255\255\190\110"

local font ---@type table
local viewWidth, viewHeight = 0, 0
local rowHeight, panelWidth, padding, fontSize = 0, 0, 0, 0

-- The top right corner, as fractions of the view, so that the panel grows down and to the left.
local cornerX, cornerY = 0.995, 0.72
local collapsed = false
local isOpenForNobody = false -- the panel stays small in a match without AIs, until the player opens it
local isSmall = false
local grabX, grabY ---@type number?, number? from the mouse to the corner while dragging

local bridge ---@type table? the WG.mcpBridge that the fields below were read from
local version ---@type number?
local teams = {} ---@type McpPanelTeam[]
local clients = {} ---@type McpPanelClient[]
local status = { listening = false, port = 0 } ---@type { listening: boolean, port: integer, problem: string? }

local panelArea ---@type McpPanelRect
local headerArea ---@type McpPanelRect
local toggleArea ---@type McpPanelRect
local rows = {} ---@type McpPanelRow[]
local notes = {} ---@type string[] lines below the teams
local buttons = {} ---@type McpPanelButton[] below the notes
local help = {} ---@type string[] lines below the buttons
local isSetupOpen = false
local copied ---@type string? the I18N key of what to do with the settings that were copied last
local isScriptsOpen = false
local scriptPage = 1
local openScript ---@type string? the script whose buttons are shown
local isDeleting = false -- whether the next press deletes the open script
local openTeamID ---@type integer? the team whose menu is open
local menuArea ---@type McpPanelRect?
local options = {} ---@type McpPanelOption[]

local displayList ---@type integer?
local blurList ---@type integer?

-- Names come from other programs and players: a color code or line break in one would spoil the text after it.
local function cleanName(name)
	return (string.stripColorCodes(name):gsub("%c", " "))
end

---@param area McpPanelRect
local function isOver(area, x, y)
	return isInRect(x, y, area.left, area.bottom, area.right, area.top)
end

---@param clientID integer?
---@return McpPanelClient?
local function getClient(clientID)
	for _, client in ipairs(clients) do
		if client.clientID == clientID then
			return client
		end
	end
end

---@param text string[] each with a color code first
---@return string[] lines that fit the panel
local function wrap(text)
	local lines = {} ---@type string[]
	for _, note in ipairs(text) do
		local color, words = note:sub(1, 4), note:sub(5)
		for _, line in ipairs(FittedText.wrap(font, words, panelWidth - 4 * padding, fontSize)) do
			lines[#lines + 1] = color .. FittedText.fit(font, line, panelWidth - 4 * padding, fontSize)
		end
	end
	return lines
end

---@param script McpLibraryScript
---@return { text: string, act: fun() }[] buttons
local function getScriptButtons(script)
	local library = bridge.scripts
	return {
		{
			text = "      " .. BAR.I18N("ui.mcpPanel.scripts." .. (script.isEnabled and "on" or "off")),
			act = function()
				library.SetEnabled(script.name, not script.isEnabled)
			end,
		},
		{
			text = "      " .. BAR.I18N("ui.mcpPanel.scripts.copy"),
			act = function()
				Spring.SetClipboard(script.code)
			end,
		},
		{
			text = "      " .. BAR.I18N(
				"ui.mcpPanel.scripts." .. (isDeleting and "sure" or script.isReadyMade and "reset" or "delete")
			),
			act = function()
				if isDeleting then
					library.Delete(script.name)
					openScript = nil
				end
				isDeleting = not isDeleting
			end,
		},
	}
end

---@return { text: string, act: fun() }[] buttons what runs, then the library
---@return string? description of the open script
local function getScripts()
	local running = bridge.GetRunningScripts()
	local list = {
		{
			text = (isScriptsOpen and "- " or "+ ") .. BAR.I18N(
				"ui.mcpPanel.scripts." .. (#running > 0 and "titleRunning" or "title"),
				{ count = #running }
			),
			act = function()
				isScriptsOpen = not isScriptsOpen
				isSetupOpen = false
				openScript, scriptPage = nil, 1
			end,
		},
	}
	if not isScriptsOpen then
		return list
	end
	for _, run in ipairs(running) do
		list[#list + 1] = {
			text = "  " .. BAR.I18N("ui.mcpPanel.scripts.stop", { script = run.script, group = cleanName(run.group) }),
			act = function()
				bridge.StopScript(run.teamID, run.group)
			end,
		}
	end
	local scripts, description = bridge.scripts.List(), nil
	local pages = math.ceil(#scripts / MAX_SHOWN_SCRIPTS)
	scriptPage = mathMin(scriptPage, pages)
	for i = (scriptPage - 1) * MAX_SHOWN_SCRIPTS + 1, mathMin(#scripts, scriptPage * MAX_SHOWN_SCRIPTS) do
		local script = scripts[i]
		local isOpen = script.name == openScript
		local record = script.record
		local detail = not script.isEnabled and "isOff" or record.runs > 0 and "record" or "unused"
		local shown = BAR.I18N("ui.mcpPanel.scripts." .. detail, { won = record.won, lost = record.lost })
		list[#list + 1] = {
			text = (isOpen and "  - " or "  + ") .. script.name .. "  " .. DIM_TEXT .. shown,
			act = function()
				openScript = not isOpen and script.name or nil
				isDeleting = false
			end,
		}
		if isOpen then
			description = cleanName(script.description)
			table.append(list, getScriptButtons(script))
		end
	end
	if pages > 1 then
		list[#list + 1] = {
			text = "  " .. BAR.I18N("ui.mcpPanel.scripts.more", { page = scriptPage, pages = pages }),
			act = function()
				scriptPage = scriptPage % pages + 1
				openScript = nil
			end,
		}
	end
	return list, description
end

---@return { text: string, act: fun() }[] buttons
---@return string[] help
local function getSetup()
	local list = {
		{
			text = (isSetupOpen and "- " or "+ ") .. BAR.I18N("ui.mcpPanel.connect"),
			act = function()
				isSetupOpen = not isSetupOpen
				isScriptsOpen = false
				copied = nil
			end,
		},
	}
	local mayWrite = Spring.GetConfigInt(MAY_WRITE_SETTING, 1) ~= 0
	table.insert(list, 1, {
		text = BAR.I18N("ui.mcpPanel.newScripts." .. (mayWrite and "on" or "off")),
		act = function()
			Spring.SetConfigInt(MAY_WRITE_SETTING, mayWrite and 0 or 1)
		end,
	})
	local scriptButtons, description = getScripts()
	table.append(scriptButtons, list)
	list = scriptButtons
	if not isSetupOpen then
		return list, description and wrap({ DIM_TEXT .. description }) or {}
	end
	local setup = ClientSetup.Get(status.port)
	if not setup then
		return list, wrap({ WARNING_TEXT .. BAR.I18N("ui.mcpPanel.noServer") })
	end
	local function addCopy(label, text, hint)
		list[#list + 1] = {
			text = BAR.I18N(label),
			act = function()
				Spring.SetClipboard(text)
				copied = hint
			end,
		}
	end
	addCopy("ui.mcpPanel.copyDesktop", setup.desktop, "ui.mcpPanel.desktopCopied")
	addCopy("ui.mcpPanel.copyCode", setup.code, "ui.mcpPanel.codeCopied")
	return list, wrap({ DIM_TEXT .. BAR.I18N(copied or "ui.mcpPanel.connectHelp", { port = status.port }) })
end

---@param team McpPanelTeam
---@return string? warning
local function getWarning(team)
	if not team.warning then
		return nil
	end
	local client = getClient(team.clientID)
	local key = team.warning == "missing" and team.code and "missingWithCode" or team.warning
	return WARNING_TEXT
		.. BAR.I18N("ui.mcpPanel.warning." .. key, {
			team = cleanName(team.name),
			client = client and cleanName(client.name),
			code = team.code,
		})
end

---@return string[] text of what keeps an AI from playing, shown also while the panel is small
local function getWarnings()
	local text = {}
	for _, team in ipairs(teams) do
		text[#text + 1] = getWarning(team)
	end
	return text
end

---@return string[]
local function getNotes()
	local text = getWarnings()
	if #teams == 0 then
		text[#text + 1] = DIM_TEXT .. BAR.I18N("ui.mcpPanel.noTeams")
	end
	if status.problem then
		text[#text + 1] = WARNING_TEXT .. BAR.I18N("ui.mcpPanel.problem", { problem = cleanName(status.problem) })
	elseif status.listening and #clients == 0 then
		text[#text + 1] = DIM_TEXT .. BAR.I18N("ui.mcpPanel.noClients", { port = status.port })
	end
	for _, team in ipairs(teams) do
		if status.listening and team.code and not team.clientID then
			text[#text + 1] = DIM_TEXT .. BAR.I18N("ui.mcpPanel.joinHelp")
			break
		end
	end
	local waiting = {}
	for _, client in ipairs(clients) do
		if not client.teamID then
			waiting[#waiting + 1] = cleanName(client.name)
		end
	end
	if #waiting > 0 then
		text[#text + 1] = DIM_TEXT .. BAR.I18N("ui.mcpPanel.waiting", { names = table.concat(waiting, ", ") })
	end
	return wrap(text)
end

---@param row McpPanelRow
local function layOutMenu(row)
	local selector = row.selector
	local height = (#clients + 1) * rowHeight + 2 * padding
	local bottom = selector.bottom - height
	if bottom < 0 then
		bottom = mathMax(0, mathMin(selector.top, viewHeight - height))
	end
	menuArea = { left = selector.left, bottom = bottom, right = selector.right, top = bottom + height }
	options = {}
	for i = 0, #clients do
		local top = bottom + height - padding - i * rowHeight
		options[i + 1] = {
			client = clients[i],
			area = {
				left = selector.left + padding,
				bottom = top - rowHeight,
				right = selector.right - padding,
				top = top,
			},
		}
	end
end

---Whether the match is one like any other, which the panel should not take room in.
---@return boolean
local function hasNobody()
	for _, team in ipairs(teams) do
		if not team.isOwn then
			return false
		end
	end
	return #teams > 0 and #clients == 0 and not status.problem
end

local function layOut()
	if hasNobody() then
		isSmall = not isOpenForNobody
	else
		isSmall = collapsed
	end
	notes = isSmall and wrap(getWarnings()) or getNotes()
	local shownTeams = isSmall and {} or teams
	buttons, help = {}, {}
	if not isSmall then
		buttons, help = getSetup()
	end
	local height = (1 + #shownTeams + #notes + #buttons + #help) * rowHeight + 2 * padding
	local right = mathFloor(mathMin(viewWidth, mathMax(panelWidth, cornerX * viewWidth)))
	local top = mathFloor(mathMin(viewHeight, mathMax(height, cornerY * viewHeight)))
	local left = right - panelWidth
	panelArea = { left = left, bottom = top - height, right = right, top = top }
	headerArea = { left = left, bottom = top - padding - rowHeight, right = right, top = top }
	toggleArea = {
		left = right - padding - rowHeight,
		bottom = headerArea.bottom,
		right = right - padding,
		top = top - padding,
	}

	rows, menuArea, options = {}, nil, {}
	for i, team in ipairs(shownTeams) do
		local rowTop = headerArea.bottom - (i - 1) * rowHeight
		local row = {
			team = team,
			area = { left = left + padding, bottom = rowTop - rowHeight, right = right - padding, top = rowTop },
			selector = {
				left = right - padding * 2 - mathFloor(panelWidth * SELECTOR_WIDTH),
				bottom = rowTop - rowHeight + padding,
				right = right - padding * 2,
				top = rowTop - padding,
			},
		}
		rows[i] = row
		if team.teamID == openTeamID then
			layOutMenu(row)
		end
	end
	if not menuArea then
		openTeamID = nil
	end
	for i, button in ipairs(buttons) do
		local buttonTop = headerArea.bottom - (#shownTeams + #notes + i - 1) * rowHeight
		button.area = {
			left = left + 2 * padding,
			bottom = buttonTop - rowHeight + padding,
			right = right - padding * 2,
			top = buttonTop - padding,
		}
	end
end

---@param area McpPanelRect
local function printLine(text, left, right, area)
	local fitted = FittedText.fit(font, text, right - left, fontSize)
	font:Print(fitted, left, FittedText.baseline(font, area.bottom, area.top, fontSize), fontSize, "o")
end

---@param lines string[]
---@param top number
local function printLines(lines, top)
	for i, text in ipairs(lines) do
		local line = {
			left = panelArea.left + 2 * padding,
			bottom = top - i * rowHeight,
			right = panelArea.right - padding,
			top = top - (i - 1) * rowHeight,
		}
		printLine(text, line.left, line.right, line)
	end
end

---@param area McpPanelRect
---@param corner number
---@param bottomColor rgba?
---@param topColor rgba?
local function drawRect(area, corner, bottomColor, topColor)
	local drawRound = WG.FlowUI.Draw.RectRound
	drawRound(area.left, area.bottom, area.right, area.top, corner, 1, 1, 1, 1, bottomColor, topColor)
end

---@param teamID integer
---@param left number
---@param area McpPanelRect the line it stands on
local function drawTeamColor(teamID, left, area)
	local red, green, blue = Spring.GetTeamColor(teamID)
	---@cast red number
	---@cast green number
	---@cast blue number
	local size = mathFloor(rowHeight * 0.5)
	local bottom = mathFloor((area.bottom + area.top - size) / 2)
	local square = { left = left, bottom = bottom, right = left + size, top = bottom + size }
	drawRect(square, size * 0.2, { red * 0.7, green * 0.7, blue * 0.7, 1 }, { red, green, blue, 1 })
end

local function drawPanel()
	local draw = WG.FlowUI.Draw
	draw.Element(panelArea.left, panelArea.bottom, panelArea.right, panelArea.top)
	for _, row in ipairs(rows) do
		drawTeamColor(row.team.teamID, row.area.left + padding, row.area)
		draw.Selector(row.selector.left, row.selector.bottom, row.selector.right, row.selector.top)
	end
	for _, button in ipairs(buttons) do
		drawRect(button.area, padding, { 0.2, 0.2, 0.2, 0.6 }, { 0.35, 0.35, 0.35, 0.6 })
	end

	font:Begin()
	font:SetTextColor(1, 1, 1, 1)
	font:SetOutlineColor(0, 0, 0, 0.6)
	local left = panelArea.left + 2 * padding
	printLine(BAR.I18N("ui.mcpPanel.title"), left, toggleArea.left, toggleArea)
	font:Print(
		isSmall and "+" or "-",
		(toggleArea.left + toggleArea.right) / 2,
		FittedText.baseline(font, toggleArea.bottom, toggleArea.top, fontSize),
		fontSize,
		"co"
	)
	for _, row in ipairs(rows) do
		local team, selector = row.team, row.selector
		local name = cleanName(team.name)
		if team.isOwn then
			name = BAR.I18N("ui.mcpPanel.ownTeam", { name = name })
		end
		printLine(name, left + rowHeight * 0.75, selector.left - padding, row.area)
		local client = getClient(team.clientID)
		local player = client and cleanName(client.name)
			or DIM_TEXT .. BAR.I18N(team.code and "ui.mcpPanel.code" or "ui.mcpPanel.nobody", { code = team.code })
		printLine(player, selector.left + 2 * padding, selector.right - rowHeight * ARROW_ROOM, row.area)
	end
	printLines(notes, headerArea.bottom - #rows * rowHeight)
	for _, button in ipairs(buttons) do
		printLine(button.text, button.area.left + padding, button.area.right - padding, button.area)
	end
	printLines(help, headerArea.bottom - (#rows + #notes + #buttons) * rowHeight)
	font:End()
end

local function drawMenu()
	if not menuArea then
		return
	end
	drawRect(menuArea, padding, { 0.12, 0.12, 0.12, 1 }, { 0.2, 0.2, 0.2, 1 })
	for _, option in ipairs(options) do
		if option.client and option.client.teamID then
			drawTeamColor(option.client.teamID, option.area.left + padding, option.area)
		end
	end
	font:Begin()
	font:SetTextColor(1, 1, 1, 1)
	font:SetOutlineColor(0, 0, 0, 0.6)
	for _, option in ipairs(options) do
		local area = option.area
		local text = option.client and cleanName(option.client.name) or DIM_TEXT .. BAR.I18N("ui.mcpPanel.nobody")
		printLine(text, area.left + padding + rowHeight * 0.75, area.right - padding, area)
	end
	font:End()
end

local function deleteLists()
	gl.DeleteList(displayList)
	displayList = nil
	WG.FlowUI.guishaderDeleteDlist(BLUR_NAME)
	blurList = nil
end

local function rebuild()
	if not bridge then
		return
	end
	layOut()
	gl.DeleteList(displayList)
	displayList = gl.CreateList(function()
		drawPanel()
		drawMenu()
	end)
	blurList = WG.FlowUI.guishaderCheckDlist(blurList, BLUR_NAME, function()
		drawRect(panelArea, WG.FlowUI.elementCorner)
	end, true)
end

local function readBridge()
	local current = WG.mcpBridge ---@type table?
	if not current then
		if bridge then
			bridge, version, openTeamID, grabX, grabY = nil, nil, nil, nil, nil
			deleteLists()
		end
		return
	end
	local currentVersion = current.GetVersion()
	if current ~= bridge or currentVersion ~= version then
		local warned = {}
		for _, team in ipairs(current == bridge and teams or {}) do
			warned[team.teamID] = team.warning
		end
		bridge, version = current, currentVersion
		teams, clients, status = current.GetTeams(), current.GetClients(), current.GetStatus()
		for _, team in ipairs(teams) do
			if team.warning and not warned[team.teamID] then
				Spring.PlaySoundFile(WARNING_SOUND, 0.6, "ui")
				break
			end
		end
		rebuild()
	end
end

---@param team McpPanelTeam
---@param client McpPanelClient?
local function choose(team, client)
	-- Read first: the bridge may change these very tables when it assigns.
	local replacedID, vacatedID = team.clientID, client and client.teamID
	local clientID = client and client.clientID
	if not bridge or clientID == replacedID then
		return
	end
	bridge.Assign(team.teamID, clientID)
	-- An AI replaced by one from another team takes over that team, so neither stands idle.
	if replacedID and vacatedID then
		bridge.Assign(vacatedID, replacedID)
	end
end

---@return McpPanelRect? area what a click at this place acts on
---@return fun()? action
local function getTarget(x, y)
	if menuArea and isOver(menuArea, x, y) then
		for _, option in ipairs(options) do
			if isOver(option.area, x, y) then
				return option.area,
					function()
						for _, row in ipairs(rows) do
							if row.team.teamID == openTeamID then
								choose(row.team, option.client)
							end
						end
						openTeamID = nil
					end
			end
		end
		return
	end
	if isOver(toggleArea, x, y) then
		return toggleArea,
			function()
				if hasNobody() then
					isOpenForNobody = isSmall
				else
					collapsed = not isSmall
				end
				openTeamID = nil
			end
	end
	for _, button in ipairs(buttons) do
		if isOver(button.area, x, y) then
			return button.area, button.act
		end
	end
	for _, row in ipairs(rows) do
		if isOver(row.selector, x, y) then
			return row.selector,
				function()
					openTeamID = openTeamID ~= row.team.teamID and row.team.teamID or nil
				end
		end
	end
end

local function isOverPanel(x, y)
	return bridge ~= nil and (isOver(panelArea, x, y) or (menuArea ~= nil and isOver(menuArea, x, y)))
end

function widget:ViewResize()
	viewWidth, viewHeight = Spring.GetViewGeometry()
	local scale = viewHeight * Spring.GetConfigFloat("ui_scale", 1)
	font = WG.fonts.getFont()
	padding = mathMax(1, WG.FlowUI.elementPadding)
	rowHeight = mathFloor(ROW_HEIGHT * scale)
	panelWidth = mathFloor(PANEL_WIDTH * scale)
	fontSize = rowHeight * FONT_SIZE
	rebuild()
end

function widget:Initialize()
	widget:ViewResize()
	readBridge()
end

function widget:Shutdown()
	deleteLists()
end

function widget:Update()
	readBridge()
end

function widget:LanguageChanged()
	rebuild()
end

function widget:TeamColorsChanged()
	rebuild()
end

function widget:DrawScreen()
	if not displayList then
		return
	end
	if blurList and WG.guishader then
		WG.guishader.InsertDlist(blurList, BLUR_NAME)
	end
	gl.CallList(displayList)

	local x, y, isPressed = Spring.GetMouseState()
	if not isOverPanel(x, y) then
		return
	end
	Spring.SetMouseCursor("cursornormal")
	local area = getTarget(x, y)
	if area then
		gl.Blending(GL.SRC_ALPHA, GL.ONE)
		local opacity = isPressed and 0.2 or 0.12
		drawRect(area, padding, { 1, 1, 1, opacity * 0.5 }, { 1, 1, 1, opacity })
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	end
end

function widget:IsAbove(x, y)
	return isOverPanel(x, y)
end

function widget:MousePress(x, y, button)
	if Spring.IsGUIHidden() then
		return false
	end
	readBridge()
	if not isOverPanel(x, y) then
		if openTeamID then
			openTeamID = nil
			rebuild()
		end
		return false
	end
	if button ~= 1 then
		return true
	end
	local _, act = getTarget(x, y)
	if act then
		Spring.PlaySoundFile(CLICK_SOUND, 0.6, "ui")
		act()
		rebuild()
	elseif isOver(headerArea, x, y) then
		grabX, grabY = panelArea.right - x, panelArea.top - y
	end
	return true
end

function widget:MouseMove(x, y)
	if grabX and grabY then
		local height = panelArea.top - panelArea.bottom
		cornerX = mathMin(viewWidth, mathMax(panelWidth, x + grabX)) / viewWidth
		cornerY = mathMin(viewHeight, mathMax(height, y + grabY)) / viewHeight
		rebuild()
	end
end

function widget:MouseRelease(_, _, button)
	if button == 1 then
		grabX, grabY = nil, nil
	end
end

function widget:GetConfigData()
	return { cornerX = cornerX, cornerY = cornerY, collapsed = collapsed }
end

function widget:SetConfigData(data)
	if type(data.cornerX) == "number" and type(data.cornerY) == "number" then
		cornerX, cornerY = data.cornerX, data.cornerY
	end
	collapsed = data.collapsed == true
end
