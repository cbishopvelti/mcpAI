local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("MCP bridge listener", function()
	local waiting ---@type table[] connections that the listener has yet to accept
	local bindError ---@type string?
	local binds ---@type integer
	local lines ---@type table[]
	local closed ---@type integer[]
	local statuses ---@type integer
	local listener ---@type McpListener

	---@return table far the far end of a new connection
	local function connect()
		local far = { sendWindow = 1e9, received = "", outgoing = "", hungUp = false, isClosed = false }
		far.socket = {
			settimeout = function() end,
			setoption = function() end,
			send = function(_, data)
				local taken = math.min(#data, far.sendWindow)
				far.received = far.received .. data:sub(1, taken)
				if taken < #data then
					return nil, "timeout", taken
				end
				return taken
			end,
			receive = function()
				local data = far.outgoing
				far.outgoing = ""
				if far.hungUp then
					return data
				end
				return nil, "timeout", data
			end,
			close = function()
				far.isClosed = true
			end,
		}
		waiting[#waiting + 1] = far.socket
		return far
	end

	before_each(function()
		waiting, bindError, binds, lines, closed, statuses = {}, nil, 0, {}, {}, 0
		local env = SpecEnv.new({
			Platform = { osFamily = "Linux" },
			socket = {
				tcp = function()
					return {
						setoption = function() end,
						settimeout = function() end,
						bind = function()
							binds = binds + 1
							return not bindError or nil, bindError
						end,
						listen = function()
							return true
						end,
						accept = function()
							return table.remove(waiting, 1)
						end,
						close = function() end,
					}
				end,
			},
		})
		local Listener = SpecEnv.include(env, "modules/mcp_bridge/listener.lua")
		listener = Listener.new(1, {
			onLine = function(peerID, line)
				lines[#lines + 1] = { peerID, line }
				if line == "close me" then
					listener:close(peerID)
				end
			end,
			onClose = function(peerID)
				closed[#closed + 1] = peerID
			end,
			onStatus = function()
				statuses = statuses + 1
			end,
		})
	end)

	it("says why it cannot listen, once, and tries again later", function()
		bindError = "address already in use"
		listener:update(0)
		listener:update(1)
		assert.equal(1, binds)
		listener:update(10)
		assert.equal(2, binds)
		assert.is_false(listener.listening)
		assert.equal("address already in use", listener.problem)
		assert.equal(1, statuses)

		bindError = nil
		listener:update(10)
		assert.is_true(listener.listening)
		assert.is_nil(listener.problem)
		assert.equal(2, statuses)
	end)

	it("splits what arrives into lines for each peer, whatever the packets were", function()
		local first, second = connect(), connect()
		first.outgoing, second.outgoing = "one\ntw", "uno\n"
		listener:update(0)
		first.outgoing = "o\nthree\n"
		listener:update(0)
		local byPeer = { {}, {} }
		for _, line in ipairs(lines) do
			table.insert(byPeer[line[1]], line[2])
		end
		assert.same({ { "one", "two", "three" }, { "uno" } }, byPeer)
	end)

	it("sends the rest later when the socket takes only part of a line", function()
		local far = connect()
		listener:update(0)
		far.sendWindow = 4
		listener:send(1, "abcdefg")
		assert.equal("abcd", far.received)
		listener:update(0)
		assert.equal("abcdefg\n", far.received)
	end)

	it("delivers the last lines before it reports a peer gone", function()
		local far = connect()
		far.outgoing, far.hungUp = "bye\n", true
		listener:update(0)
		assert.same({ { 1, "bye" } }, lines)
		assert.same({ 1 }, closed)
	end)

	it("reads nothing more from a peer that a line made it close", function()
		local far = connect()
		far.outgoing = "close me\nmore\n"
		listener:update(0)
		assert.same({ { 1, "close me" } }, lines)
		assert.same({ 1 }, closed)
		assert.is_true(far.isClosed)
	end)

	it("closes a peer whose line never ends, and one that stopped reading", function()
		local endless, deaf = connect(), connect()
		listener:update(0)
		endless.outgoing = string.rep("x", 1024 * 1024 + 1)
		deaf.sendWindow = 0
		listener:update(0)
		assert.same({ 1 }, closed)
		listener:send(2, string.rep("x", 9 * 1024 * 1024))
		assert.same({ 1, 2 }, closed)
	end)

	it("closes everything on shutdown", function()
		local far = connect()
		listener:update(0)
		listener:shutdown()
		assert.is_true(far.isClosed)
		assert.same({ 1 }, closed)
	end)
end)
