local SpecEnv = VFS.Include("spec/support/spec_env.lua")

local PATH = "LuaUI/Config/MCPScripts.json"

describe("MCP script library", function()
	local library ---@type McpLibrary
	local files ---@type table<string, string>
	local now ---@type integer
	local isReadOnly ---@type boolean

	before_each(function()
		files, now, isReadOnly = {}, 100, false
		local env = SpecEnv.new({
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
				time = function()
					return now
				end,
				remove = function(path)
					files[path] = nil
				end,
				rename = function(from, to)
					files[from], files[to] = nil, files[from]
				end,
			},
		})
		library = SpecEnv.include(env, "modules/mcp_bridge/scripts/library.lua")({
			{ name = "raid", description = "Raids", code = "wait(1)" },
		})
	end)

	local function saveAs(author, name, code)
		return library.Save({ name = name, description = "d", code = code or "wait(2)", author = author })
	end

	local function names()
		local list = {}
		for i, script in ipairs(library.List()) do
			list[i] = script.name
		end
		return list
	end

	it("has the game's scripts from the start, and takes changes to them back", function()
		assert.are.equal("game", library.Get("raid").author)
		assert.is_nil(saveAs("player", "raid", "wait(3)"))
		local script = library.Get("raid")
		assert.are.same({ "player", true, "wait(3)" }, { script.author, script.isReadyMade, script.code })
		assert.is_nil(library.Delete("raid"))
		assert.are.equal("wait(1)", library.Get("raid").code)
		assert.matches("keeps its name", library.Rename("raid", "other"))
	end)

	it("lets clients change only what they wrote, and nothing that is turned off", function()
		assert.matches("not yours", library.CheckAiMaySave("raid", "wait(9)"))
		assert.is_nil(library.CheckAiMaySave("raid", "wait(1)"))
		saveAs("ai", "raid", "wait(1)")
		assert.are.equal("Raids", library.Get("raid").description)
		saveAs("ai", "dodge")
		assert.is_nil(library.CheckAiMaySave("dodge", "wait(9)"))
		library.SetEnabled("dodge", false)
		assert.matches("turned the script dodge off", library.CheckAiMaySave("dodge", "wait(9)"))
		library.SetEnabled("dodge", true)
		saveAs("player", "dodge", "wait(4)")
		assert.matches("not yours", library.CheckAiMaySave("dodge", "wait(9)"))
		for _, name in ipairs({ "", "a b", "../x", ("x"):rep(41) }) do
			assert.is_string(library.CheckAiMaySave(name, "wait(1)"))
		end
	end)

	it("adds up records, and lists the best first", function()
		saveAs("ai", "dodge")
		library.AddRecords({ dodge = { runs = 1, won = 1 }, gone = { runs = 1 } })
		library.AddRecords({ dodge = { runs = 2 }, raid = { destroyed = 50 } })
		assert.are.equal(3, library.Get("dodge").record.runs)
		assert.is_nil(library.Get("gone"))
		assert.are.same({ "dodge", "raid" }, names())
	end)

	it("renames with the record, but not onto another", function()
		saveAs("ai", "dodge")
		saveAs("ai", "other")
		library.AddRecords({ dodge = { won = 2 } })
		assert.matches("already", library.Rename("dodge", "other"))
		assert.is_nil(library.Rename("dodge", "evade"))
		assert.is_nil(library.Get("dodge"))
		assert.are.equal(2, library.Get("evade").record.won)
	end)

	it("forgets the client's script unused for longest when full, never the player's", function()
		saveAs("player", "mine")
		for i = 1, 59 do
			now = now + 1
			saveAs("ai", "s" .. i)
		end
		library.AddRecords({ s1 = { runs = 1 } })
		now = now + 1
		saveAs("ai", "last")
		assert.is_nil(library.Get("s2"))
		assert.is_table(library.Get("s1"))
		assert.is_table(library.Get("mine"))
		assert.are.equal(61, #library.List()) -- with the one of the game
	end)

	it("survives a broken file, one cut short, and a folder it cannot write to", function()
		saveAs("ai", "dodge")
		files[PATH .. ".new"], files[PATH] = files[PATH], nil
		assert.is_table(library.Get("dodge"))
		files = { [PATH] = "{ broken" }
		assert.are.same({ "raid" }, names())
		isReadOnly = true
		assert.matches("read%-only", saveAs("ai", "dodge"))
	end)

	it("comes with scripts whose code compiles", function()
		for _, script in ipairs(VFS.Include("modules/mcp_bridge/scripts/ready_made.lua")) do
			assert.is_nil(library.CheckName(script.name))
			assert.is_true(#script.description <= 300)
			assert.is_function(assert(loadstring(script.code)))
		end
	end)
end)
