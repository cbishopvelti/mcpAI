-- Short lessons from earlier matches, which every client reads when it gets its team. Clients write them, and so does the
-- player. The match and the lobby share them through a file, which is read anew each time, because either may have
-- changed it. What one game teaches does not hold in another, so each has a file of its own.

local MAX_READ = 12 -- each client reads all of these again at every step
local MAX_KEPT = 40 -- with those that are turned off
local MAX_TEXT = 240 -- characters

---@class McpLesson
---@field id integer
---@field text string
---@field author "ai"|"player" who wrote the text as it is now
---@field isEnabled boolean whether clients read it

---@param isZeroK boolean
---@return McpLessons
return function(isZeroK)
	local PATH = isZeroK and "LuaUI/Config/MCPLessonsZeroK.json" or "LuaUI/Config/MCPLessons.json"
	local NEW_PATH = PATH .. ".new"

	---@class McpLessons
	local Lessons = { MAX_READ = MAX_READ, MAX_TEXT = MAX_TEXT }

	---@param path string
	---@return { lastID: integer, lessons: McpLesson[] }?
	local function readFile(path)
		local file = io.open(path, "r")
		if not file then
			return nil
		end
		local text = file:read("*a")
		file:close()
		local isRead, data = pcall(Json.decode, text)
		if isRead and type(data) == "table" and type(data.lessons) == "table" then
			data.lastID = tonumber(data.lastID) or 0
			return data
		end
	end

	---@return { lastID: integer, lessons: McpLesson[] }
	local function read()
		-- the new file is there only when writing was cut short
		return readFile(PATH) or readFile(NEW_PATH) or { lastID = 0, lessons = {} }
	end

	---@param data { lastID: integer, lessons: McpLesson[] }
	---@return string? err
	local function write(data)
		local file, err = io.open(NEW_PATH, "w")
		if not file then
			return "The lessons could not be saved: " .. tostring(err)
		end
		file:write(Json.encode(data))
		file:close()
		os.remove(PATH) -- Windows does not rename onto a file
		os.rename(NEW_PATH, PATH)
	end

	---@param lessons McpLesson[]
	---@param id any
	---@return McpLesson?
	---@return integer? index
	local function find(lessons, id)
		for i, lesson in ipairs(lessons) do
			if lesson.id == id then
				return lesson, i
			end
		end
	end

	---@param lessons McpLesson[]
	---@return integer
	local function countRead(lessons)
		local count = 0
		for _, lesson in ipairs(lessons) do
			count = count + (lesson.isEnabled and 1 or 0)
		end
		return count
	end

	---@param lessons McpLesson[]
	---@return { id: integer, text: string, by_player: boolean? }[]
	local function toRows(lessons)
		local rows = {}
		for _, lesson in ipairs(lessons) do
			if lesson.isEnabled then
				rows[#rows + 1] = { id = lesson.id, text = lesson.text, by_player = lesson.author == "player" or nil }
			end
		end
		return rows
	end

	---@param text any
	---@return string? text on one line
	---@return string? err
	local function clean(text)
		if type(text) ~= "string" then
			return nil, "A lesson needs a text"
		end
		text = text:gsub("[%s%c]+", " "):match("^ ?(.-) ?$")
		if text == "" or #text > MAX_TEXT then
			return nil, "A lesson has 1 to " .. MAX_TEXT .. " characters"
		end
		return text
	end

	---@param data { lastID: integer, lessons: McpLesson[] }
	---@param text string
	---@param author "ai"|"player"
	---@return McpLesson
	local function add(data, text, author)
		data.lastID = data.lastID + 1
		local lesson = { id = data.lastID, text = text, author = author, isEnabled = true }
		data.lessons[#data.lessons + 1] = lesson
		return lesson
	end

	---@return McpLesson[] lessons the oldest first
	function Lessons.List()
		return read().lessons
	end

	---@param id integer
	---@return McpLesson?
	function Lessons.Get(id)
		return (find(read().lessons, id))
	end

	---@return { id: integer, text: string, by_player: boolean? }[]? rows as clients read them, nil without any
	function Lessons.GetForClients()
		local rows = toRows(read().lessons)
		return rows[1] and rows or nil
	end

	---A lesson that a client may change: one that it reads, and that is not the player's.
	---@param lessons McpLesson[]
	---@param id any
	---@return McpLesson?
	---@return string|integer errOrIndex
	local function findForClient(lessons, id)
		local lesson, index = find(lessons, id)
		if not lesson or not lesson.isEnabled then
			return nil, "There is no lesson " .. tostring(id)
		elseif lesson.author == "player" then
			return nil, "Lesson " .. id .. " is the player's, and not yours to change"
		end
		return lesson, index
	end

	---What clients do, all of it or nothing.
	---@param params { add: { text: string, replaces: integer? }[]?, remove: integer[]? }
	---@return table? result
	---@return string? err
	function Lessons.Change(params)
		local additions, removals = params.add or {}, params.remove or {}
		if type(additions) ~= "table" or type(removals) ~= "table" then
			return nil, "`add` and `remove` are lists"
		elseif not additions[1] and not removals[1] then
			return nil, "Give lessons to `add`, or IDs to `remove`"
		end
		local data = read()
		local lessons = data.lessons
		for _, id in ipairs(removals) do
			local lesson, found = findForClient(lessons, id)
			if not lesson then
				return nil, found --[[@as string]]
			end
			table.remove(lessons, found --[[@as integer]])
		end
		local saved = {}
		for i, addition in ipairs(additions) do
			local text, err = clean(type(addition) == "table" and addition.text)
			if not text then
				return nil, err
			end
			local lesson
			for _, other in ipairs(lessons) do
				if other.text == text then
					lesson = other
				end
			end
			if lesson and not lesson.isEnabled then
				return nil, "The player turned this lesson off: " .. text
			elseif type(addition.replaces) == "number" then
				local replaced, found = findForClient(lessons, addition.replaces)
				if not replaced then
					return nil, found --[[@as string]]
				elseif not lesson then
					replaced.text = text
					lesson = replaced
				end
			end
			lesson = lesson or add(data, text, "ai")
			saved[i] = lesson.id
		end
		if countRead(lessons) > MAX_READ then
			return nil,
				("There is room for %d lessons. Replace or remove some of these, or merge two: %s"):format(
					MAX_READ,
					Json.encode(toRows(read().lessons))
				)
		elseif #lessons > MAX_KEPT then
			return nil, "There is no room, because the player keeps many lessons turned off. Replace one of yours"
		end
		local err = write(data)
		if err then
			return nil, err
		end
		return { saved = saved[1] and saved or nil, room_for = MAX_READ - countRead(lessons) }
	end

	---What the player does.
	---@param id integer? nil for a new one
	---@param text string
	---@param isEnabled boolean
	---@return integer? id
	---@return string? err
	function Lessons.Save(id, text, isEnabled)
		local cleaned, err = clean(text)
		if not cleaned then
			return nil, err
		end
		local data = read()
		local lesson = find(data.lessons, id)
		if not lesson then
			if #data.lessons >= MAX_KEPT then
				return nil, "There is room for " .. MAX_KEPT .. " lessons. Delete one first"
			end
			lesson = add(data, cleaned, "player")
			lesson.isEnabled = false
		elseif lesson.text ~= cleaned then
			lesson.text, lesson.author = cleaned, "player"
		end
		if isEnabled and not lesson.isEnabled and countRead(data.lessons) >= MAX_READ then
			return nil, "AIs read up to " .. MAX_READ .. " lessons. Turn one off or delete it first"
		end
		lesson.isEnabled = isEnabled
		err = write(data)
		if err then
			return nil, err
		end
		return lesson.id
	end

	---@param id integer
	---@return string? err
	function Lessons.Delete(id)
		local data = read()
		local _, index = find(data.lessons, id)
		if index then
			table.remove(data.lessons, index)
		end
		return write(data)
	end

	return Lessons
end
