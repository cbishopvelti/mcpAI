-- Which client plays which team. A client has one team at most, and a team one client at most.

---@class McpSeat
---@field seatID integer new each time a client gets a team, so that anything late for an earlier one is recognised
---@field teamID TeamID
---@field clientID integer

---@class McpSeats
---@field private teamIDs TeamID[]
---@field private isKnown table<TeamID, boolean>
---@field private onChange fun(clientID: integer, seat: McpSeat?)
---@field private seatByTeam table<TeamID, McpSeat>
---@field private seatByClient table<integer, McpSeat>
---@field private lastSeatID integer
local Seats = {}
Seats.__index = Seats

---@param teamIDs TeamID[] the teams that a client may play
---@param onChange fun(clientID: integer, seat: McpSeat?) called once for each client whose team changed
---@return McpSeats
function Seats.new(teamIDs, onChange)
	local isKnown = {}
	for _, teamID in ipairs(teamIDs) do
		isKnown[teamID] = true
	end
	return setmetatable({
		teamIDs = teamIDs,
		isKnown = isKnown,
		onChange = onChange,
		seatByTeam = {},
		seatByClient = {},
		lastSeatID = 0,
	}, Seats)
end

---@param teamID TeamID
---@return McpSeat?
function Seats:ofTeam(teamID)
	return self.seatByTeam[teamID]
end

---@param clientID integer
---@return McpSeat?
function Seats:ofClient(clientID)
	return self.seatByClient[clientID]
end

---@return McpSeat[] seats in the order of the teams
function Seats:list()
	local seats = {}
	for _, teamID in ipairs(self.teamIDs) do
		seats[#seats + 1] = self.seatByTeam[teamID]
	end
	return seats
end

---@private
---@param seat McpSeat?
function Seats:vacate(seat)
	if seat then
		self.seatByTeam[seat.teamID] = nil
		self.seatByClient[seat.clientID] = nil
	end
end

---Gives the team to the client, taking each from its present partner. Without a client, frees the team.
---@param teamID TeamID
---@param clientID integer?
function Seats:assign(teamID, clientID)
	local displaced = self.seatByTeam[teamID]
	if not self.isKnown[teamID] or (displaced and displaced.clientID) == clientID then
		return
	end
	self:vacate(displaced)
	local seat
	if clientID then
		self:vacate(self.seatByClient[clientID])
		self.lastSeatID = self.lastSeatID + 1
		seat = { seatID = self.lastSeatID, teamID = teamID, clientID = clientID }
		self.seatByTeam[teamID] = seat
		self.seatByClient[clientID] = seat
	end
	if displaced then
		self.onChange(displaced.clientID, nil)
	end
	if clientID then
		self.onChange(clientID, seat)
	end
end

---Gives a new client the first of these teams that is free. Without one, reports that it has no team.
---@param clientID integer
---@param teamIDs TeamID[]
function Seats:welcome(clientID, teamIDs)
	for _, teamID in ipairs(teamIDs) do
		if self.isKnown[teamID] and not self.seatByTeam[teamID] then
			self:assign(teamID, clientID)
			return
		end
	end
	self.onChange(clientID, nil)
end

---For a client that has gone; reports nothing.
---@param clientID integer
function Seats:remove(clientID)
	self:vacate(self.seatByClient[clientID])
end

return Seats
