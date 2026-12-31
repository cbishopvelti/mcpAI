-- Notices the AIs that do not play, so that the player can see to it: no chat has joined, or the LLM in it makes no calls.
-- A connection alone says little, because an MCP server stays connected while its chat has long stopped.

local JOIN_SECONDS = 20 -- a server finds the match within a few seconds
local START_SECONDS = 30
local QUIET_SECONDS = 90 -- an LLM may think for a while between two calls

---@alias McpWarning "missing"|"silent"|"quiet"

---@class McpWatchedClient
---@field seatedAt number
---@field isActive boolean a call of its LLM is running
---@field lastActive number?

---@class McpClientWatch
---@field private now number real seconds since this began
---@field private startedAt number? when the match started
---@field private clients table<integer, McpWatchedClient>
---@field private freeSince table<TeamID, number>
local ClientWatch = {}
ClientWatch.__index = ClientWatch

---@return McpClientWatch
function ClientWatch.new()
	return setmetatable({ now = 0, startedAt = nil, clients = {}, freeSince = {} }, ClientWatch)
end

---@param seconds number
---@param hasStarted boolean
function ClientWatch:advance(seconds, hasStarted)
	self.now = self.now + seconds
	if hasStarted and not self.startedAt then
		self.startedAt = self.now
	end
end

---@param clientID integer one whose server tells when its LLM makes calls
function ClientWatch:add(clientID)
	self.clients[clientID] = { seatedAt = self.now, isActive = false }
end

---@param clientID integer
function ClientWatch:onSeat(clientID)
	if self.clients[clientID] then
		self.clients[clientID].seatedAt = self.now
	end
end

---@param clientID integer
---@param isActive boolean
function ClientWatch:onActivity(clientID, isActive)
	local client = self.clients[clientID]
	if client then
		client.isActive = isActive
		client.lastActive = self.now
	end
end

---@param clientID integer
function ClientWatch:remove(clientID)
	self.clients[clientID] = nil
end

---@param teamID TeamID one that an LLM should play by itself
---@param clientID integer? the client that has it
---@return McpWarning?
function ClientWatch:check(teamID, clientID)
	if not self.startedAt then
		return nil
	elseif not clientID then
		self.freeSince[teamID] = self.freeSince[teamID] or self.now
		return self.now - math.max(self.freeSince[teamID], self.startedAt) >= JOIN_SECONDS and "missing" or nil
	end
	self.freeSince[teamID] = nil
	local client = self.clients[clientID]
	if not client or client.isActive then
		return nil
	end
	local begin = math.max(client.seatedAt, self.startedAt)
	if not client.lastActive or client.lastActive < begin then
		return self.now - begin >= START_SECONDS and "silent" or nil
	end
	return self.now - client.lastActive >= QUIET_SECONDS and "quiet" or nil
end

return ClientWatch
