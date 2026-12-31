local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local VIEW_WIDTH, VIEW_HEIGHT = 1920, 1080

-- A bridge that keeps seats as the README of the module says.
local function newBridge(teams, clients)
	local version = 1
	local bridge = { status = { listening = true, port = 51235 }, running = {}, stopped = {}, scripts = {} }
	local library = {
		{ name = "raid", description = "Raids", code = "wait(1)", isEnabled = true, isReadyMade = true },
		{ name = "dodge", description = "Dodges", code = "wait(2)", isEnabled = true },
	}
	library[1].record = { runs = 3, won = 2, lost = 1 }
	library[2].record = { runs = 0, won = 0, lost = 0 }
	bridge.library = library
	function bridge.scripts.List()
		return library
	end
	function bridge.scripts.SetEnabled(name, isEnabled)
		library[name == "raid" and 1 or 2].isEnabled = isEnabled
	end
	function bridge.scripts.Delete(name)
		table.remove(library, name == "raid" and 1 or 2)
	end
	function bridge.GetRunningScripts()
		return bridge.running
	end
	function bridge.StopScript(teamID, group)
		bridge.stopped[#bridge.stopped + 1] = teamID .. group
	end
	function bridge.GetVersion()
		return version
	end
	function bridge.GetStatus()
		return bridge.status
	end
	function bridge.GetTeams()
		return teams
	end
	function bridge.GetClients()
		return clients
	end
	function bridge.Assign(teamID, clientID)
		version = version + 1
		for _, team in ipairs(teams) do
			if team.teamID == teamID then
				team.clientID = clientID
			elseif clientID and team.clientID == clientID then
				team.clientID = nil
			end
		end
		for _, client in ipairs(clients) do
			client.teamID = nil
			for _, team in ipairs(teams) do
				if team.clientID == client.clientID then
					client.teamID = team.teamID
				end
			end
		end
	end
	return bridge
end

describe("MCP Panel widget", function()
	local widget ---@type table<string, any>
	local WG ---@type table<string, any>
	local printed ---@type { text: string, x: number, y: number }[] what the panel's display list shows
	local lists ---@type table<integer, boolean>
	local teams ---@type table[]
	local clients ---@type table[]
	local clipboard ---@type string?
	local sounds ---@type string[]
	local settings ---@type table<string, integer>
	local archive ---@type string where the game is

	local function start(config)
		widget, printed, lists, sounds = {}, {}, {}, {}
		local noop = function() end
		local font = setmetatable({
			GetTextWidth = function(_, text)
				return #text / 2
			end,
			GetTextHeight = function()
				return 0.5
			end,
			Print = function(_, text, x, y)
				printed[#printed + 1] = { text = string.stripColorCodes(text), x = x, y = y }
			end,
		}, {
			__index = function()
				return noop
			end,
		})
		local flowUI = {
			elementPadding = 3,
			elementCorner = 4,
			Draw = { RectRound = noop, Element = noop, Selector = noop },
			guishaderCheckDlist = noop,
			guishaderDeleteDlist = noop,
		}
		WG = { FlowUI = flowUI, fonts = {
			getFont = function()
				return font
			end,
		} }
		local env = SpecEnv.new({
			widget = widget,
			WG = WG,
			GL = {},
			Game = { gameName = "BAR", gameVersion = "$VERSION" },
			gl = {
				CreateList = function(draw)
					printed = {}
					draw()
					lists[#lists + 1] = true
					return #lists
				end,
				DeleteList = function(list)
					if list then
						lists[list] = false
					end
				end,
			},
			BAR = {
				I18N = function(key, values)
					local text = key:match("[^.]+$")
					for _, value in pairs(values or {}) do
						text = text .. " " .. value
					end
					return text
				end,
			},
			Spring = {
				GetViewGeometry = function()
					return VIEW_WIDTH, VIEW_HEIGHT
				end,
				GetConfigFloat = function(_, default)
					return default
				end,
				GetConfigInt = function(name, default)
					return settings[name] or default
				end,
				SetConfigInt = function(name, value)
					settings[name] = value
				end,
				GetTeamColor = function()
					return 1, 0, 0
				end,
				IsGUIHidden = function()
					return false
				end,
				PlaySoundFile = function(name)
					sounds[#sounds + 1] = name
				end,
				SetClipboard = function(text)
					clipboard = text
				end,
			},
		})
		env.VFS.GetArchivePath = function()
			return archive
		end
		SpecEnv.include(env, "modules/mcp_bridge/widgets/gui_mcp_panel.lua")
		if config then
			widget:SetConfigData(config)
		end
		widget:Initialize()
	end

	local function shows(text)
		for _, line in ipairs(printed) do
			if line.text == text then
				return true
			end
		end
		return false
	end

	-- The last one drawn, which is on top: an open menu repeats the names in the rows.
	local function find(text)
		for i = #printed, 1, -1 do
			if printed[i].text == text then
				return printed[i].x, printed[i].y
			end
		end
		error("the panel does not show " .. text)
	end

	local function clickAt(x, y, button)
		local taken = widget:MousePress(x, y, button or 1)
		widget:MouseRelease(x, y, button or 1)
		widget:Update()
		return taken
	end

	-- Opens the menu of the team on the same line as its name, and picks an entry.
	local function pick(teamName, entry)
		local _, y = find(teamName)
		local selectorX
		for _, line in ipairs(printed) do
			if line.y == y and line.text ~= teamName then
				selectorX = line.x
			end
		end
		clickAt(selectorX, y)
		clickAt(find(entry))
	end

	local function seats()
		local result = {}
		for _, team in ipairs(teams) do
			result[team.teamID] = team.clientID or "nobody"
		end
		return result
	end

	before_each(function()
		settings = {}
		clipboard, archive = nil, "/bar/games/mcpAI.sdd"
		teams = {
			{ teamID = 0, name = "Chris", isOwn = true },
			{ teamID = 1, name = "Red", isOwn = false, clientID = 1 },
			{ teamID = 2, name = "Blue", isOwn = false, clientID = 2 },
		}
		clients = {
			{ clientID = 1, name = "alpha", teamID = 1 },
			{ clientID = 2, name = "beta", teamID = 2 },
			{ clientID = 3, name = "gamma" },
		}
	end)

	it("is hidden while there is no bridge, and leaves the mouse alone", function()
		start()
		widget:Update()
		assert.equal(0, #printed)
		assert.is_false(widget:MousePress(VIEW_WIDTH - 50, VIEW_HEIGHT * 0.7, 1))

		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		local x, y = find("title")
		assert.is_true(widget:IsAbove(x, y))

		WG.mcpBridge = nil
		widget:Update()
		assert.is_false(widget:IsAbove(x, y))
		for _, alive in ipairs(lists) do
			assert.is_false(alive)
		end
	end)

	it("shows each team with its AI, and the AIs that wait", function()
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		for _, text in ipairs({ "ownTeam Chris", "Red", "Blue", "nobody", "alpha", "beta", "waiting gamma" }) do
			assert.is_true(shows(text), text)
		end
	end)

	it("warns of an AI that nobody plays, with a sound once, and even while it is small", function()
		start({ cornerX = 1, cornerY = 1, collapsed = true })
		local bridge = newBridge(teams, clients)
		WG.mcpBridge = bridge
		widget:Update()
		assert.same({}, sounds)
		teams = table.map(teams, table.copy)
		teams[2].warning = "quiet"
		teams[3].warning, teams[3].clientID, teams[3].code = "missing", nil, "4827"
		bridge.GetTeams = function()
			return teams
		end
		bridge.Assign(0, nil)
		widget:Update()
		bridge.Assign(0, nil)
		widget:Update()
		assert.equal(1, #sounds)
		local text = {}
		for _, line in ipairs(printed) do
			text[#text + 1] = line.text
		end
		text = table.concat(text, " ")
		assert.is_truthy(text:find("quiet", 1, true) and text:find("alpha", 1, true))
		assert.is_truthy(text:find("missingWithCode", 1, true) and text:find("4827", 1, true))
	end)

	it("turns off and on whether AIs may write scripts", function()
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		clickAt(find("on"))
		assert.equal(0, settings.MCPNewScripts)
		clickAt(find("off"))
		assert.equal(1, settings.MCPNewScripts)
		assert.is_true(shows("on"))
	end)

	it("gives a free team to a waiting AI", function()
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		pick("ownTeam Chris", "gamma")
		assert.same({ [0] = 3, 1, 2 }, seats())
		assert.is_false(shows("waiting gamma"))
	end)

	it("moves an AI to a free team", function()
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		pick("ownTeam Chris", "beta")
		assert.same({ [0] = 2, 1, "nobody" }, seats())
	end)

	it("swaps the AIs of two teams", function()
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		pick("Red", "beta")
		assert.same({ [0] = "nobody", 2, 1 }, seats())
	end)

	it("replaces an AI with a waiting one, which leaves the first without a team", function()
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		pick("Red", "gamma")
		assert.same({ [0] = "nobody", 3, 2 }, seats())
		assert.is_true(shows("waiting alpha"))
	end)

	it("frees a team", function()
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		pick("Red", "nobody")
		assert.same({ [0] = "nobody", "nobody", 2 }, seats())
	end)

	it("changes nothing when the menu is left with a click elsewhere", function()
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		local lines = #printed
		clickAt(find("alpha"))
		assert.is_true(#printed > lines)
		assert.is_false(clickAt(5, 5))
		assert.equal(lines, #printed)
		assert.same({ [0] = "nobody", 1, 2 }, seats())
	end)

	it("takes other mouse buttons without acting, so no order goes to the ground below", function()
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		local lines = #printed
		local x, y = find("alpha")
		assert.is_true(clickAt(x, y, 3))
		assert.equal(lines, #printed)
	end)

	it("shows the code of a team that nobody plays", function()
		start()
		teams[2].clientID, teams[2].code = nil, "4827"
		teams[3].code = "1605"
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		assert.is_true(shows("code 4827"))
		assert.is_false(shows("code 1605"))
		assert.is_true(shows("joinHelp"))
	end)

	it("says why nobody can play", function()
		teams, clients = {}, {}
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		assert.is_true(shows("noTeams"))
		assert.is_true(shows("noClients 51235"))

		WG.mcpBridge = newBridge(teams, clients)
		WG.mcpBridge.status = { listening = false, port = 51235, problem = "port taken" }
		widget:Update()
		assert.is_true(shows("problem port taken"))
		assert.is_false(shows("noClients 51235"))
	end)

	it("gives the settings for Claude, and then says where they go", function()
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		assert.is_false(shows("copyDesktop"))
		clickAt(find("+ connect"))
		assert.is_true(shows("connectHelp 51235"))
		clickAt(find("copyDesktop"))
		assert.is_truthy(clipboard:find('"/bar/games/mcpAI.sdd/server"', 1, true))
		assert.is_true(shows("desktopCopied 51235"))
		clickAt(find("copyCode"))
		assert.is_truthy(clipboard:find("^claude mcp add"))
		clickAt(find("- connect"))
		assert.is_false(shows("copyDesktop"))
	end)

	it("lists the scripts, stops those that run, and turns off, copies and deletes the rest", function()
		start()
		local bridge = newBridge(teams, clients)
		WG.mcpBridge = bridge
		bridge.running = { { teamID = 1, group = "army", script = "raid" } }
		widget:Update()
		assert.is_false(shows("  + dodge  unused 0 0"))
		local function clickLine(start)
			for _, line in ipairs(printed) do
				if line.text:find(start, 1, true) == 1 then
					return clickAt(line.x, line.y)
				end
			end
			error("the panel does not show " .. start)
		end
		clickLine("+ titleRunning 1")
		clickLine("  stop")
		assert.are.same({ "1army" }, bridge.stopped)
		assert.is_true(shows("  + dodge  unused 0 0"))
		clickLine("  + raid")
		assert.is_true(shows("Raids"))
		assert.is_true(shows("      reset"))
		clickLine("      on")
		assert.is_false(bridge.library[1].isEnabled)
		clickLine("  - raid  isOff")
		clickLine("  + dodge")
		clickLine("      copy")
		assert.are.equal("wait(2)", clipboard)
		clickLine("      delete")
		assert.are.equal(2, #bridge.library)
		clickLine("      sure")
		assert.are.equal(1, #bridge.library)
	end)

	it("says so when the game came without the server", function()
		archive = "/bar/packages/0a1b.sdp"
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		clickAt(find("+ connect"))
		assert.is_true(shows("noServer"))
		assert.is_false(shows("copyDesktop"))
	end)

	it("stays small in a match without AIs until the player opens it", function()
		teams, clients = { { teamID = 0, name = "Chris", isOwn = true } }, {}
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		assert.is_false(shows("noClients 51235"))
		clickAt(find("+"))
		assert.is_true(shows("noClients 51235"))
		clickAt(find("-"))
		assert.is_false(shows("noClients 51235"))
		clients[1] = { clientID = 1, name = "alpha" }
		WG.mcpBridge.Assign(0, 1)
		widget:Update()
		assert.is_true(shows("alpha"))
	end)

	it("shows names without the color codes and line breaks in them", function()
		clients[1].name = "\255\1\1\1al\npha"
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		assert.is_true(shows("al pha"))
	end)

	it("remembers where it was dragged to, on the screen, and that it was collapsed", function()
		start()
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		local x, y = find("title")
		widget:MousePress(x, y, 1)
		widget:MouseMove(x - 300, y + 100)
		widget:MouseRelease(x - 300, y + 100, 1)
		local movedX, movedY = find("title")
		assert.near(x - 300, movedX, 1)
		assert.near(y + 100, movedY, 1)
		clickAt(find("-"))
		assert.is_false(shows("Red"))

		local config = widget:GetConfigData()
		start(config)
		WG.mcpBridge = newBridge(teams, clients)
		widget:Update()
		assert.same({ movedX, movedY }, { find("title") })
		assert.is_false(shows("Red"))

		widget:MousePress(movedX, movedY, 1)
		widget:MouseMove(-5000, -5000)
		x, y = find("title")
		assert.is_true(x >= 0 and y >= 0)
	end)
end)
