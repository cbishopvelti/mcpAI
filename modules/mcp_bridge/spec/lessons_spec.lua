local SpecEnv = VFS.Include("spec/support/spec_env.lua")

describe("MCP lessons", function()
	local env ---@type table
	local lessons ---@type McpLessons
	local files ---@type table<string, string>
	local isReadOnly ---@type boolean

	before_each(function()
		files, isReadOnly = {}, false
		env = SpecEnv.new({
			io = {
				open = function(path, mode)
					if mode == "w" and isReadOnly then
						return nil, "read-only"
					elseif mode == "r" and not files[path] then
						return nil
					end
					return {
						read = function()
							return files[path]
						end,
						write = function(_, text)
							files[path] = text
						end,
						close = function() end,
					}
				end,
			},
			os = {
				remove = function(path)
					files[path] = nil
				end,
				rename = function(from, to)
					files[from], files[to] = nil, files[from]
				end,
			},
		})
		lessons = SpecEnv.include(env, "modules/mcp_bridge/lessons.lua")(false)
	end)

	local function add(...)
		local additions = {}
		for i, text in ipairs({ ... }) do
			additions[i] = { text = text }
		end
		return lessons.Change({ add = additions })
	end

	local function fill()
		for i = 1, lessons.MAX_READ do
			assert.is_truthy(add("Lesson " .. i))
		end
	end

	it("go from one match to the next, on one line each", function()
		assert.is_nil(lessons.GetForClients())
		assert.same({ saved = { 1, 2 }, room_for = 10 }, add("Scout\n  first. ", "Keep an army home."))
		local later = SpecEnv.include(env, "modules/mcp_bridge/lessons.lua")(false)
		assert.same(
			{ { id = 1, text = "Scout first." }, { id = 2, text = "Keep an army home." } },
			later.GetForClients()
		)
	end)

	it("of one game stay out of the other", function()
		add("Scout.")
		assert.same({}, SpecEnv.include(env, "modules/mcp_bridge/lessons.lua")(true).List())
	end)

	it("can be improved and removed by clients, all of a call or nothing", function()
		add("Scout.", "Build walls.")
		assert.same(
			{ saved = { 1, 3 }, room_for = 10 },
			lessons.Change({ add = { { text = "Scout twice.", replaces = 1 }, { text = "Raid." } }, remove = { 2 } })
		)
		assert.same({ { id = 1, text = "Scout twice." }, { id = 3, text = "Raid." } }, lessons.GetForClients())
		local before = lessons.List()
		for _, params in ipairs({
			{},
			{ add = "Scout." },
			{ add = { "Scout." } },
			{ add = { { text = "New." }, { text = " \n" } } },
			{ add = { { text = ("x"):rep(lessons.MAX_TEXT + 1) } } },
			{ add = { { text = "New.", replaces = 9 } } },
			{ add = { { text = "New." } }, remove = { 9 } },
			{ remove = { 1, 1 } },
		}) do
			local result, err = lessons.Change(params)
			assert.is_nil(result)
			assert.is_string(err)
			assert.same(before, lessons.List())
		end
	end)

	it("never get the ID of one that is gone", function()
		add("One.")
		lessons.Change({ remove = { 1 } })
		assert.same({ 2 }, add("Two.").saved)
	end)

	it("are not kept twice", function()
		add("Scout.")
		assert.same({ saved = { 1 }, room_for = 11 }, add("Scout."))
	end)

	it("of the player are not a client's to change", function()
		assert.equal(1, lessons.Save(nil, "Build anti-air.", true))
		add("Scout.")
		lessons.Save(2, "Scout often.", true)
		assert.same({
			{ id = 1, text = "Build anti-air.", by_player = true },
			{ id = 2, text = "Scout often.", by_player = true },
		}, lessons.GetForClients())
		assert.is_nil(lessons.Change({ remove = { 1 } }))
		assert.is_nil(lessons.Change({ add = { { text = "Scout.", replaces = 2 } } }))
	end)

	it("stay a client's when the player only turns them off, and do not come back then", function()
		add("Scout.")
		lessons.Save(1, "Scout.", false)
		assert.equal("ai", lessons.Get(1).author)
		assert.is_nil(lessons.GetForClients())
		assert.is_truthy(select(2, add("Scout.")):find("turned this lesson off", 1, true))
		assert.is_nil(lessons.Change({ remove = { 1 } }))
	end)

	it("have a limit, at which a client is shown what it can merge", function()
		fill()
		local result, err = add("One more.")
		assert.is_nil(result)
		assert.is_truthy(err:find("Lesson 12", 1, true))
		assert.is_nil(err:find("One more", 1, true))
		assert.equal(0, lessons.Change({ add = { { text = "One more." } }, remove = { 5 } }).room_for)

		assert.is_nil(lessons.Save(nil, "Mine.", true))
		assert.equal(12, #lessons.List())
		local id = lessons.Save(nil, "Mine.", false)
		assert.is_nil(lessons.Save(id, "Mine.", true))
		lessons.Delete(1)
		assert.equal(id, lessons.Save(id, "Mine.", true))
	end)

	it("survive a write that was cut short, and tell when they cannot be saved", function()
		add("Scout.")
		local path = next(files)
		files[path .. ".new"], files[path] = files[path], nil
		assert.equal(1, #lessons.List())
		isReadOnly = true
		assert.is_truthy(select(2, add("Raid.")):find("read-only", 1, true))
		assert.is_truthy(select(2, lessons.Save(1, "Raid.", true)):find("read-only", 1, true))
	end)
end)
