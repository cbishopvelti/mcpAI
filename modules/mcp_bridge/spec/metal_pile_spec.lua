local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local SECOND = 30

describe("MCP metal pile", function()
	local MetalPile, pile, second

	before_each(function()
		MetalPile = SpecEnv.include(SpecEnv.new({ Game = { gameSpeed = SECOND } }), "modules/mcp_bridge/metal_pile.lua")
		pile, second = MetalPile.new(), 200
	end)

	---@return integer[] when it was news, in seconds from the start of this run
	local function run(seconds, metal, perSecond, income, storage)
		local news = {}
		for i = 1, seconds do
			second = second + 1
			if pile:check(metal + i * perSecond, storage or 10000, income or 10, second * SECOND) then
				news[#news + 1] = i
			end
		end
		return news
	end

	it("is news after a while, again later, and anew once it was spent", function()
		assert.same({ 21, 141 }, run(200, 600, 1))
		assert.same({}, run(1, 300, 0))
		assert.same({ 21 }, run(30, 600, 0))
	end)

	it("is no news while it is small for the income, or falls", function()
		assert.same({}, run(100, 1700, 0, 60))
		assert.same({ 21 }, run(30, 1900, 0, 60))
		pile = MetalPile.new()
		assert.same({}, run(50, 1200, -10))
	end)

	it("goes by the storage when that is small, and leaves out the start of the match", function()
		assert.same({ 21 }, run(30, 360, 0, 20, 500))
		pile, second = MetalPile.new(), 0
		assert.same({ 140 }, run(150, 1000, 0, 2, 1000))
	end)

	it("is not put off by a burst of reclaimed metal", function()
		run(15, 700, 0, 10)
		run(1, 700, 0, 120)
		assert.same({ 5 }, run(5, 700, 0, 10))
	end)

	it("tells what is lacking", function()
		assert.equal("energy", MetalPile.GetLack(50, 1000, { 7 }))
		assert.equal("factory_orders", MetalPile.GetLack(500, 1000, { 7 }))
		assert.equal("build_power", MetalPile.GetLack(500, 1000, {}))
	end)
end)
