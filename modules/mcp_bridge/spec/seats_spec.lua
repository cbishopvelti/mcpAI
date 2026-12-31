local Seats = VFS.Include("modules/mcp_bridge/seats.lua")

describe("MCP bridge seats", function()
	local seats ---@type McpSeats
	local changes ---@type table[] { clientID, teamID or false }

	before_each(function()
		changes = {}
		seats = Seats.new({ 1, 2 }, function(clientID, seat)
			changes[#changes + 1] = { clientID, seat and seat.teamID or false }
		end)
	end)

	it("gives a new client the first free team it is offered, or tells it that there is none", function()
		seats:welcome(10, { 2, 1 })
		seats:welcome(11, { 2, 1 })
		seats:welcome(12, { 2, 1 })
		assert.same({ { 10, 2 }, { 11, 1 }, { 12, false } }, changes)
	end)

	it("offers no team that is not in the match", function()
		seats:welcome(10, { 7 })
		seats:assign(7, 10)
		assert.same({ { 10, false } }, changes)
	end)

	it("takes a client and a team from their present partners", function()
		seats:welcome(10, { 1 })
		seats:welcome(11, { 2 })
		changes = {}
		seats:assign(1, 11)
		assert.same({ { 10, false }, { 11, 1 } }, changes)
		assert.is_nil(seats:ofTeam(2))
		assert.is_nil(seats:ofClient(10))
		assert.equal(1, #seats:list())
	end)

	it("reports nothing when nothing changes", function()
		seats:welcome(10, { 1 })
		changes = {}
		seats:assign(1, 10)
		seats:assign(2, nil)
		assert.same({}, changes)
	end)

	it("frees a team", function()
		seats:welcome(10, { 1 })
		seats:assign(1, nil)
		assert.same({ 10, false }, changes[2])
		seats:welcome(11, { 1 })
		seats:remove(11)
		assert.equal(3, #changes)
		assert.same({}, seats:list())
	end)

	it("numbers a seat anew when the client gets the team back", function()
		seats:welcome(10, { 1 })
		local before = seats:ofTeam(1).seatID
		seats:assign(1, nil)
		seats:assign(1, 10)
		assert.are_not.equal(before, seats:ofTeam(1).seatID)
	end)
end)
