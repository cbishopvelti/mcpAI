-- A line-based, non-blocking TCP listener for programs on this computer.

local HOST = "127.0.0.1"
local RETRY_SECONDS = 5
local BACKLOG = 16
local MAX_INBOUND_BYTES = 1024 * 1024 -- one line
local MAX_OUTBOUND_BYTES = 8 * 1024 * 1024 -- a client that stopped reading

---@class McpPeer
---@field socket table
---@field inbound string[] pieces of the line that is still arriving
---@field inboundBytes integer
---@field outbound string

---@class McpListenerCallbacks
---@field onLine fun(peerID: integer, line: string)
---@field onClose fun(peerID: integer) also after a `close` from this side
---@field onStatus fun() when `problem` or `listening` changes

---@class McpListener
---@field port integer
---@field listening boolean
---@field problem string? why it is not listening
---@field private callbacks McpListenerCallbacks
---@field private server table?
---@field private wait number seconds until the next attempt to listen
---@field private peers table<integer, McpPeer>
---@field private lastPeerID integer
local Listener = {}
Listener.__index = Listener

---@param port integer
---@param callbacks McpListenerCallbacks
---@return McpListener
function Listener.new(port, callbacks)
	return setmetatable({
		port = port,
		listening = false,
		problem = nil,
		callbacks = callbacks,
		server = nil,
		wait = 0,
		peers = {},
		lastPeerID = 0,
	}, Listener)
end

---@private
function Listener:listen()
	local server = socket.tcp()
	-- Without this, Linux keeps the port taken for a minute after a reload. On Windows it would let two games share it.
	if Platform.osFamily ~= "Windows" then
		server:setoption("reuseaddr", true)
	end
	local bound, err = server:bind(HOST, self.port)
	if bound then
		bound, err = server:listen(BACKLOG)
	end
	local problem = not bound and tostring(err) or nil
	if bound then
		server:settimeout(0)
		self.server = server
	else
		server:close()
		self.wait = RETRY_SECONDS
	end
	if problem ~= self.problem or bound then
		self.listening = self.server ~= nil
		self.problem = problem
		self.callbacks.onStatus()
	end
end

---@private
function Listener:accept()
	local client = self.server:accept()
	while client do
		client:settimeout(0)
		client:setoption("tcp-nodelay", true)
		self.lastPeerID = self.lastPeerID + 1
		self.peers[self.lastPeerID] = { socket = client, inbound = {}, inboundBytes = 0, outbound = "" }
		client = self.server:accept()
	end
end

---@param peerID integer
function Listener:close(peerID)
	local peer = self.peers[peerID]
	if peer then
		self.peers[peerID] = nil
		peer.socket:close()
		self.callbacks.onClose(peerID)
	end
end

---@private
function Listener:flush(peerID)
	local peer = self.peers[peerID]
	if not peer or peer.outbound == "" then
		return
	end
	local lastByte, err, partialByte = peer.socket:send(peer.outbound)
	peer.outbound = peer.outbound:sub((lastByte or partialByte or 0) + 1)
	if (err and err ~= "timeout") or #peer.outbound > MAX_OUTBOUND_BYTES then
		self:close(peerID)
	end
end

---@private
function Listener:receive(peerID)
	local peer = self.peers[peerID]
	local data, err, partial = peer.socket:receive("*a")
	data = data or partial or ""
	-- a callback may close the peer
	while self.peers[peerID] and data ~= "" do
		local lineEnd = data:find("\n", 1, true)
		local piece = lineEnd and data:sub(1, lineEnd - 1) or data
		peer.inbound[#peer.inbound + 1] = piece
		peer.inboundBytes = peer.inboundBytes + #piece
		if peer.inboundBytes > MAX_INBOUND_BYTES then
			self:close(peerID)
			return
		end
		if not lineEnd then
			break
		end
		local line = table.concat(peer.inbound)
		peer.inbound = {}
		peer.inboundBytes = 0
		data = data:sub(lineEnd + 1)
		self.callbacks.onLine(peerID, line)
	end
	-- "*a" reports a peer that hung up as success, with the last of its data
	if err ~= "timeout" then
		self:close(peerID)
	end
end

---@param peerID integer
---@param line string without the newline
function Listener:send(peerID, line)
	local peer = self.peers[peerID]
	if peer then
		peer.outbound = peer.outbound .. line .. "\n"
		self:flush(peerID)
	end
end

---@param deltaTime number seconds since the last call
function Listener:update(deltaTime)
	if not self.server then
		self.wait = self.wait - deltaTime
		if self.wait > 0 then
			return
		end
		self:listen()
		if not self.server then
			return
		end
	end
	self:accept()
	for peerID in pairs(self.peers) do
		self:flush(peerID)
		if self.peers[peerID] then
			self:receive(peerID)
		end
	end
end

function Listener:shutdown()
	for peerID in pairs(self.peers) do
		self:close(peerID)
	end
	if self.server then
		self.server:close()
	end
	self.server = nil
	self.listening = false
end

return Listener
