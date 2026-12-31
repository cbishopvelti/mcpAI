local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "MCP Listener",
		desc = "Lets AIs on this computer play teams over MCP, in games without other players",
		author = "Chris",
		date = "December 2026",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

local ClientNames = require("modules/mcp_bridge/client_names")
local ClientWatch = require("modules/mcp_bridge/client_watch")
local Codes = require("modules/mcp_bridge/codes")
local GameSpeed = require("modules/mcp_bridge/game_speed")
local Instructions = require("modules/mcp_bridge/instructions")
local Lessons = require("modules/mcp_bridge/lessons")
local Listener = require("modules/mcp_bridge/listener")
local ScriptLibrary = require("modules/mcp_bridge/scripts/library")
local Seats = require("modules/mcp_bridge/seats")
local Teams = require("modules/mcp_bridge/teams")
local UiFacts = require("modules/mcp_bridge/ui_facts")

local library = ScriptLibrary(require("modules/mcp_bridge/scripts/ready_made"))

local lessons = Lessons(UiFacts.IS_ZERO_K)

local PROTOCOL = 2
local DEFAULT_PORT = 51235
local CHECK_SECONDS = 1
local START_SECONDS = 60 -- in which the gadget tells a new client of the start of the match
local MAX_LISTED_SCRIPTS = 30 -- for a client, which reads them all

local NO_TEAM_FREE = 'No team is free for you. The "AI players" panel in the game shows a code for each team that is: '
	.. "ask the player for it, and join again with it. They can also pick you there by name."
local NO_AI_TEAM = "This match has no team for you, and none can be added while it runs. Ask the player to add an AI over MCP in the "
	.. "lobby and start a new match. The lobby shows a code for it: join again with that."
local CODE_NOT_HERE = "This match was started without the code %s, and none can be added while it runs. If the player made the code "
	.. "in the lobby after the start, it is for the next match. Tell them to leave this match and press Start in the lobby. "
	.. "Do not join again: you get your team when that match loads. They may have to write to you then."
local CODE_NOT_HERE_BUT_OTHERS =
	' Or, to play in this match, they can give you a code that the "AI players" panel in the game shows.'
local CODE_TAKEN = "Another chat already plays the team with the code %s. Ask the player to end that chat, or to pick you for the team "
	.. 'in the "AI players" panel in the game.'
local TEAM_TAKEN = "The player took your team away, and gives out teams in the MCP panel."

---@class McpClient
---@field clientID integer
---@field name string unique among the clients
---@field code string? from the lobby, that it joined with
---@field isSettled boolean whether it was told its first seat

-- LuaUI reloads between two updates of the gadget, which knows by this that the seats are gone only for a moment.
local RUN_ID = os.date("%H:%M:%S") .. tostring({})

local listener ---@type McpListener
local seats ---@type McpSeats
local clients = {} ---@type table<integer, McpClient>
local requests = {} ---@type McpRequest[] what the gadget has yet to take
local scriptStops = {} ---@type { teamID: TeamID, group: string }[] what the gadget has yet to stop
local runningScripts = {} ---@type table[] as the gadget last told
local loaded ---@type McpLoad? as the gadget last told
local ownTeamID ---@type TeamID?
local playableTeamIDs = {} ---@type TeamID[]
local hasMcpTeams = false
local chosenKeys = {} ---@type table<TeamID, string> the client that the player chose for the team in the lobby, or `none`
-- The engine has an ID for the match only once it starts, and clients may connect before that.
local matchID = string.format("%x-%x", os.time(), math.random(0, 0xFFFFFF))
local version = 0
local checkTimer = 0
local watch = ClientWatch.new()
local warnings = {} ---@type table<TeamID, McpWarning>

---@return string?
local function getEngineMatchID()
	return Game.gameID or Spring.GetGameRulesParam("GameID")
end

local function log(text)
	Spring.Echo("[MCP Listener] " .. text)
end

---@return string? reason why this game may not be played over the bridge
local function getRefusal()
	if Spring.IsReplay() then
		return "this is a replay"
	elseif not Teams.IsOnlyHuman(Spring.GetLocalPlayerID()) then
		return "another player is in this game"
	end
end

---@param clientID integer
---@param message table
local function send(clientID, message)
	listener:send(clientID, Json.encode(message))
end

--------------------------------------------------------------------------------
-- Seats -----------------------------------------------------------------------

---@param teamID TeamID
---@return string
local function getTeamName(teamID)
	return Teams.GetName(teamID) or ("Team " .. teamID)
end

---@param code string? that the client joined with
---@return string
local function explainNoTeam(code)
	local hasFreeCode = false
	for _, teamID in ipairs(playableTeamIDs) do
		if code and chosenKeys[teamID] == code then
			return CODE_TAKEN:format(code)
		end
		local _, _, isDead = Spring.GetTeamInfo(teamID, false)
		if Codes.IsCode(chosenKeys[teamID]) and not isDead and not seats:ofTeam(teamID) then
			hasFreeCode = true
		end
	end
	if code then
		return CODE_NOT_HERE:format(code) .. (hasFreeCode and CODE_NOT_HERE_BUT_OTHERS or "")
	end
	return hasFreeCode and NO_TEAM_FREE or NO_AI_TEAM
end

---@param clientID integer
---@param seat McpSeat?
local function onSeatChanged(clientID, seat)
	version = version + 1
	local client = clients[clientID]
	watch:onSeat(clientID)
	if seat then
		log(client.name .. " plays " .. getTeamName(seat.teamID))
		local role = seat.teamID == ownTeamID and "helper" or "ai"
		send(clientID, {
			type = "seat",
			team_id = seat.teamID,
			team_name = getTeamName(seat.teamID),
			role = role,
			starting = Spring.GetGameFrame() < START_SECONDS * Game.gameSpeed,
			loaded = loaded,
			instructions = Instructions.Get(role, role == "ai" and Teams.GetInstructions(seat.teamID) or nil),
			lessons = lessons.GetForClients(),
		})
	else
		log(client.name .. " has no team")
		send(clientID, { type = "seat", reason = client.isSettled and TEAM_TAKEN or explainNoTeam(client.code) })
	end
	client.isSettled = true
end

local function findPlayableTeams()
	for _, teamID in ipairs(Spring.GetTeamList()) do
		if Teams.IsMcpTeam(teamID) then
			playableTeamIDs[#playableTeamIDs + 1] = teamID
			hasMcpTeams = true
			chosenKeys[teamID] = Teams.GetChosenClientKey(teamID)
		end
	end
	if not Spring.GetSpectatingState() then
		ownTeamID = Spring.GetLocalTeamID()
		playableTeamIDs[#playableTeamIDs + 1] = ownTeamID
		chosenKeys[ownTeamID] = Spring.GetModOptions().mcp_player_client
	end
	table.sort(playableTeamIDs)
end

---The teams for a new client, best first: the one it had, the one chosen for it in the lobby, then those that still live
---and were not chosen for another. The player's own is left out where there are teams for AIs, because the player means to
---play it.
---@param previousTeamID TeamID?
---@param clientKey string?
---@param wantsOwnTeam boolean whether it asks to help the player, and for no other team
---@return TeamID[]
local function getOffers(previousTeamID, clientKey, wantsOwnTeam)
	local offers = { previousTeamID }
	for _, teamID in ipairs(playableTeamIDs) do
		if clientKey and chosenKeys[teamID] == clientKey then
			offers[#offers + 1] = teamID
		end
	end
	if wantsOwnTeam then
		if not chosenKeys[ownTeamID] then
			offers[#offers + 1] = ownTeamID
		end
		return offers
	end
	for _, teamID in ipairs(playableTeamIDs) do
		local _, _, isDead = Spring.GetTeamInfo(teamID, false)
		if not isDead and not chosenKeys[teamID] and not (hasMcpTeams and teamID == ownTeamID) then
			offers[#offers + 1] = teamID
		end
	end
	return offers
end

--------------------------------------------------------------------------------
-- Clients ---------------------------------------------------------------------

local function greet(clientID, hello)
	if hello.type ~= "hello" or type(hello.name) ~= "string" or type(hello.protocol) ~= "number" then
		listener:close(clientID)
		return
	elseif hello.protocol ~= PROTOCOL then
		send(clientID, {
			type = "rejected",
			reason = string.format("this game speaks protocol %d, not %g", PROTOCOL, hello.protocol),
		})
		listener:close(clientID)
		return
	end
	local isTaken = {}
	for _, client in pairs(clients) do
		isTaken[client.name] = true
	end
	clients[clientID] = {
		clientID = clientID,
		name = ClientNames.MakeUnique(hello.name, isTaken),
		code = Codes.IsCode(hello.client_key) and hello.client_key or nil,
		isSettled = false,
		attackReadings = {},
	}
	if hello.reports_activity == true then
		watch:add(clientID)
	end
	version = version + 1
	send(clientID, {
		type = "welcome",
		protocol = PROTOCOL,
		game_id = matchID,
		game = Game.gameName,
		map = Game.mapName,
	})
	local previous = hello.previous
	local isSameMatch = type(previous) == "table" and previous.game_id == matchID
	seats:welcome(
		clientID,
		getOffers(isSameMatch and previous.team_id or nil, hello.client_key, hello.own_team == true)
	)
end

---@param clientID integer
---@return string? refusal
local function getSpeedRefusal(clientID)
	if #seats:list() > 1 then
		return "Another AI plays in this game, so the speed is the player's to change"
	elseif not Spring.GetSpectatingState() and seats:ofClient(clientID).teamID ~= ownTeamID then
		return "The player plays in this game, so the speed is theirs to change"
	end
end

local function onRequest(clientID, request)
	local response = { type = "response", id = request.id, ok = false }
	local params = request.params or {}
	local seat = seats:ofClient(clientID)
	if request.method == "save_lessons" and type(params) == "table" then
		-- by a client without a team too, whose match may just be over
		response.result, response.error = lessons.Change(params)
		response.ok = response.result ~= nil
	elseif not seat then
		response.error = "You have no team"
	elseif type(request.method) ~= "string" or type(params) ~= "table" then
		response.error = "A request needs a method, and an object of params"
	elseif request.method == "set_game_speed" then
		response.error = getSpeedRefusal(clientID)
		if not response.error then
			response.result, response.error = GameSpeed.Set(params)
			response.ok = response.result ~= nil
		end
	else
		requests[#requests + 1] = {
			clientID = clientID,
			teamID = seat.teamID,
			id = request.id,
			method = request.method,
			params = params,
		}
		return
	end
	send(clientID, response)
end

---Tells how long the client took to read of attacks, which nothing else in the log or the replay does.
local function logAttackReadings(client)
	local readings = client.attackReadings
	if not readings[1] then
		return
	end
	local list = {}
	for i, reading in ipairs(readings) do
		list[i] = string.format("%d+%d", reading.time, reading.delay)
	end
	log(client.name .. " read of attacks at (game second + seconds until read): " .. table.concat(list, " "))
	client.attackReadings = {}
end

local function onLine(clientID, line)
	local decoded, message = pcall(Json.decode, line)
	if not decoded or type(message) ~= "table" then
		listener:close(clientID)
	elseif not clients[clientID] then
		greet(clientID, message)
	elseif message.type == "request" then
		onRequest(clientID, message)
	elseif message.type == "activity" then
		watch:onActivity(clientID, message.active == true)
	elseif message.type == "attack_read" and type(message.time) == "number" then
		local readings = clients[clientID].attackReadings
		readings[#readings + 1] = { time = message.time, delay = Spring.GetGameSeconds() - message.time }
	end
end

local function onClose(clientID)
	local client = clients[clientID]
	if client then
		logAttackReadings(client)
		log(client.name .. " disconnected")
		seats:remove(clientID)
		watch:remove(clientID)
		clients[clientID] = nil
		version = version + 1
	end
end

local function onStatus()
	version = version + 1
	log(listener.problem and ("cannot listen: " .. listener.problem) or ("listening on port " .. listener.port))
end

--------------------------------------------------------------------------------
-- For the gadget --------------------------------------------------------------

---@param load McpLoad? that the match comes from a saved game
---@return McpSeat[] seats
---@return McpRequest[] requests
---@return { teamID: TeamID, group: string }[] stops
---@return string runID
local function take(load)
	loaded = load
	local taken, stops = requests, scriptStops
	requests, scriptStops = {}, {}
	return seats:list(), taken, stops, RUN_ID
end

---@param clientID integer
---@param message table
---@param seatID integer? given for what only matters while the client still has that seat
local function deliver(clientID, message, seatID)
	if clients[clientID] then
		local seat = seats:ofClient(clientID)
		if not seatID or (seat and seat.seatID == seatID) then
			send(clientID, message)
		end
	end
end

---@return { isMetalMap: boolean, metal: McpSpot[], geo: McpSpot[] }? spots nil until they are known
local function getSpots()
	local finder = UiFacts.GetSpotFinder()
	if not finder then
		return nil
	end
	local lists = { metal = finder.allMetalSpots or {}, geo = finder.allGeoSpots or {} }
	local spots = { isMetalMap = finder.isMetalMap or false }
	for kind, list in pairs(lists) do
		spots[kind] = {}
		for i, spot in ipairs(list) do
			spots[kind][i] = { x = spot.x, z = spot.z, worth = spot.worth }
		end
	end
	return spots
end

---@param isMetal boolean
---@param index integer in the list from getSpots
---@param unitDefID UnitDefID
---@param facing integer
---@return { x: number, z: number }[] positions with the full yield, whether or not something is in the way
local function getSpotPositions(isMetal, index, unitDefID, facing)
	local finder = UiFacts.GetSpotFinder()
	local spot = (isMetal and finder.allMetalSpots or finder.allGeoSpots)[index]
	return finder.GetBuildingPositions(spot, unitDefID, facing, false)
end

---The scripts that clients may run, as they read them.
---@return table[]
local function listScripts()
	local rows = {}
	for _, script in ipairs(library.List()) do
		if script.isEnabled and #rows < MAX_LISTED_SCRIPTS then
			local record = script.record
			rows[#rows + 1] = {
				name = script.name,
				description = script.description,
				record = record.runs > 0 and {
					matches = record.matches,
					won = record.won,
					lost = record.lost,
					failed_runs = record.failed,
					metal_destroyed = record.destroyed,
					metal_lost = record.losses,
				} or nil,
			}
		end
	end
	return rows
end

---@param name string
---@param description string?
---@param code string
---@return string? err
local function saveScript(name, description, code)
	return library.Save({ name = name, description = description, code = code, author = "ai" })
end

---@param running table[]
local function showScripts(running)
	local shown = {}
	local isSpectator, hasFullView = Spring.GetSpectatingState()
	for _, script in ipairs(running) do
		if (isSpectator and hasFullView) or Spring.AreTeamsAllied(Spring.GetLocalTeamID(), script.teamID) then
			shown[#shown + 1] = script
		end
	end
	local hasChanged = #shown ~= #runningScripts
	for i, script in ipairs(shown) do
		local before = runningScripts[i]
		if
			not before
			or script.teamID ~= before.teamID
			or script.group ~= before.group
			or script.script ~= before.script
		then
			hasChanged = true
		end
	end
	runningScripts = shown
	if hasChanged then
		version = version + 1
	end
end

local GADGET_FUNCTIONS = {
	McpGetScript = library.Get,
	McpCheckScript = library.CheckAiMaySave,
	McpSaveScript = saveScript,
	McpListScripts = listScripts,
	McpRecordScripts = library.AddRecords,
	McpShowScripts = showScripts,
	McpTake = take,
	McpDeliver = deliver,
	McpGetUnitText = UiFacts.GetUnitText,
	McpGetSpots = getSpots,
	McpGetSpotPositions = getSpotPositions,
}

--------------------------------------------------------------------------------
-- For the panel ---------------------------------------------------------------

local bridge = {}

function bridge.GetVersion()
	return version
end

function bridge.GetStatus()
	return { listening = listener.listening, port = listener.port, problem = listener.problem }
end

function bridge.GetTeams()
	local teams = {}
	for i, teamID in ipairs(playableTeamIDs) do
		local seat = seats:ofTeam(teamID)
		local chosenKey = chosenKeys[teamID]
		teams[i] = {
			teamID = teamID,
			name = getTeamName(teamID),
			isOwn = teamID == ownTeamID,
			clientID = seat and seat.clientID,
			code = Codes.IsCode(chosenKey) and chosenKey or nil,
			warning = warnings[teamID],
		}
	end
	return teams
end

function bridge.GetClients()
	local list = {}
	for clientID, client in pairs(clients) do
		local seat = seats:ofClient(clientID)
		list[#list + 1] = { clientID = clientID, name = client.name, teamID = seat and seat.teamID }
	end
	table.sort(list, function(a, b)
		return a.clientID < b.clientID
	end)
	return list
end

bridge.scripts = library

---Those of enemies are left out.
---@return { teamID: TeamID, group: string, script: string, units: integer, seconds: integer, problem: string? }[]
function bridge.GetRunningScripts()
	return runningScripts
end

---@param teamID TeamID
---@param group string
function bridge.StopScript(teamID, group)
	scriptStops[#scriptStops + 1] = { teamID = teamID, group = group }
end

function bridge.Assign(teamID, clientID)
	if clientID == nil or clients[clientID] then
		seats:assign(teamID, clientID)
	end
end

---Looks for AIs that nobody plays, or whose LLM has stopped.
local function updateWarnings()
	for _, teamID in ipairs(playableTeamIDs) do
		local warning
		local _, _, isDead = Spring.GetTeamInfo(teamID, false)
		if Teams.IsForMcp(teamID) and not isDead and not Spring.IsGameOver() then
			local seat = seats:ofTeam(teamID)
			warning = watch:check(teamID, seat and seat.clientID)
		end
		if warning ~= warnings[teamID] then
			warnings[teamID] = warning
			version = version + 1
			log(getTeamName(teamID) .. (warning and (" is not being played: " .. warning) or " is being played"))
		end
	end
end

--------------------------------------------------------------------------------
-- Callins ---------------------------------------------------------------------

-- So that clients get their teams back after a reload of LuaUI
function widget:GetConfigData()
	return { matchID = matchID, engineMatchID = getEngineMatchID() }
end

function widget:SetConfigData(data)
	if data.matchID and data.engineMatchID and data.engineMatchID == getEngineMatchID() then
		matchID = data.matchID
	end
end

function widget:Initialize()
	local refusal = getRefusal()
	if refusal then
		log("not available: " .. refusal)
		widgetHandler:RemoveWidget()
		return
	end
	findPlayableTeams()
	seats = Seats.new(playableTeamIDs, onSeatChanged)
	listener = Listener.new(Spring.GetConfigInt("MCPBridgePort", DEFAULT_PORT), {
		onLine = onLine,
		onClose = onClose,
		onStatus = onStatus,
	})
	for name, func in pairs(GADGET_FUNCTIONS) do
		widgetHandler:RegisterGlobal(name, func)
	end
	WG.mcpBridge = bridge
end

function widget:Shutdown()
	if listener then
		WG.mcpBridge = nil
		for name in pairs(GADGET_FUNCTIONS) do
			widgetHandler:DeregisterGlobal(name)
		end
		for _, client in pairs(clients) do
			logAttackReadings(client)
		end
		listener:shutdown()
	end
end

function widget:Update(deltaTime)
	watch:advance(deltaTime, Spring.GetGameFrame() > 0)
	checkTimer = checkTimer + deltaTime
	if checkTimer >= CHECK_SECONDS then
		checkTimer = 0
		local refusal = getRefusal()
		if refusal then
			log("stopped: " .. refusal)
			widgetHandler:RemoveWidget()
			return
		end
		updateWarnings()
	end
	listener:update(deltaTime)
end
