-- The scripts that clients may run by name: those that come with the game, and those that clients or the player wrote,
-- each with a record of how it did. The match and the lobby share them through a file, which is read anew each time,
-- because either may have changed it.

---@param readyMade { name: string, description: string, code: string }[]
---@return McpLibrary
return function(readyMade)
	local PATH = "LuaUI/Config/MCPScripts.json"
	local NEW_PATH = PATH .. ".new"
	local MAX_SCRIPTS = 60
	local MAX_NAME, MAX_DESCRIPTION, MAX_CODE = 40, 300, 16000 -- characters

	---@class McpScriptRecord
	---@field matches integer
	---@field won integer
	---@field lost integer
	---@field runs integer
	---@field failed integer runs that ended with an error
	---@field destroyed integer the metal in the enemies that its units destroyed, as far as the team saw
	---@field losses integer the metal in the units it lost

	---@class McpLibraryScript
	---@field name string
	---@field description string
	---@field code string
	---@field author "game"|"ai"|"player" who wrote the code as it is now
	---@field isReadyMade boolean whether it came with the game, though the player may have changed it since
	---@field isEnabled boolean whether clients may run it
	---@field record McpScriptRecord
	---@field usedAt integer when a client last ran it, by the computer's clock

	---@class McpLibrary
	local Library = {}

	local original = {} ---@type table<string, { name: string, description: string, code: string }>
	for _, script in ipairs(readyMade) do
		original[script.name] = script
	end

	---@param path string
	---@return table<string, table>? saved by name
	local function readFile(path)
		local file = io.open(path, "r")
		if not file then
			return nil
		end
		local text = file:read("*a")
		file:close()
		local isRead, data = pcall(Json.decode, text)
		if isRead and type(data) == "table" and type(data.scripts) == "table" then
			return data.scripts
		end
	end

	---@return table<string, table> saved what differs from the scripts of the game, by name
	local function read()
		-- the new file is there only when writing was cut short
		return readFile(PATH) or readFile(NEW_PATH) or {}
	end

	---@param saved table<string, table>
	---@return string? err
	local function write(saved)
		local file, err = io.open(NEW_PATH, "w")
		if not file then
			return "The script library could not be saved: " .. tostring(err)
		end
		file:write(Json.encode({ scripts = saved }))
		file:close()
		os.remove(PATH) -- Windows does not rename onto a file
		os.rename(NEW_PATH, PATH)
	end

	---@param name string
	---@param entry table? as saved
	---@return McpLibraryScript?
	local function toScript(name, entry)
		local source = original[name]
		if not source and not (entry and entry.code) then
			return nil -- a script of the game that it no longer has
		end
		entry = entry or {}
		local record = {}
		for _, field in ipairs({ "matches", "won", "lost", "runs", "failed", "destroyed", "losses" }) do
			record[field] = entry.record and tonumber(entry.record[field]) or 0
		end
		return {
			name = name,
			description = entry.description or (source and source.description) or "",
			code = entry.code or source.code,
			author = entry.code and entry.author or "game",
			isReadyMade = source ~= nil,
			isEnabled = entry.isEnabled ~= false,
			record = record,
			usedAt = entry.usedAt or 0,
		}
	end

	---@param a McpLibraryScript
	---@param b McpLibraryScript
	---@return boolean
	local function isBetter(a, b)
		local x, y = a.record, b.record
		if x.won ~= y.won then
			return x.won > y.won
		elseif x.destroyed - x.losses ~= y.destroyed - y.losses then
			return x.destroyed - x.losses > y.destroyed - y.losses
		end
		return a.name < b.name
	end

	---@return McpLibraryScript[] scripts the one with the best record first
	function Library.List()
		local saved, scripts = read(), {}
		for name in pairs(original) do
			scripts[#scripts + 1] = toScript(name, saved[name])
		end
		for name, entry in pairs(saved) do
			if not original[name] then
				scripts[#scripts + 1] = toScript(name, entry)
			end
		end
		table.sort(scripts, isBetter)
		return scripts
	end

	---@param name string
	---@return McpLibraryScript?
	function Library.Get(name)
		return toScript(name, read()[name])
	end

	---@param name any
	---@return string? err
	function Library.CheckName(name)
		if type(name) ~= "string" or #name > MAX_NAME or not name:find("^[%w_%-]+$") then
			return "A name has up to " .. MAX_NAME .. " letters, digits, _ and -"
		end
	end

	---Makes room by forgetting what a client wrote and has not used for longest.
	---@param saved table<string, table>
	---@return boolean hasRoom
	local function makeRoom(saved)
		local count, oldest = 0, nil
		for name, entry in pairs(saved) do
			if entry.code then
				count = count + 1
				if entry.author == "ai" and (not oldest or (entry.usedAt or 0) < (saved[oldest].usedAt or 0)) then
					oldest = name
				end
			end
		end
		if count < MAX_SCRIPTS then
			return true
		elseif oldest then
			saved[oldest] = nil
			return true
		end
		return false
	end

	---Whether a client may keep code under this name.
	---@param name any
	---@param code string
	---@return string? err
	function Library.CheckAiMaySave(name, code)
		local err = Library.CheckName(name)
		if err then
			return err
		end
		local script = Library.Get(name)
		if script and not script.isEnabled then
			return "The player turned the script " .. name .. " off. Do not run it under another name either"
		elseif script and script.author ~= "ai" and script.code ~= code then
			return "The library has another script " .. name .. ", which is not yours to change. Choose another name"
		end
	end

	---@param script { name: string, description: string?, code: string, author: "ai"|"player" }
	---@return string? err
	function Library.Save(script)
		local err = Library.CheckName(script.name)
		if err then
			return err
		elseif type(script.code) ~= "string" or script.code == "" or #script.code > MAX_CODE then
			return "The code must have 1 to " .. MAX_CODE .. " characters"
		end
		local saved = read()
		local before = toScript(script.name, saved[script.name])
		if
			before
			and before.code == script.code
			and (script.description or before.description) == before.description
		then
			return nil
		elseif before and before.code == script.code and before.author ~= "ai" and script.author == "ai" then
			return nil -- a client ran it with its code, and has no say in the description
		elseif not (saved[script.name] and saved[script.name].code) and not makeRoom(saved) then
			return "The library is full. Delete a script first"
		end
		local entry = saved[script.name] or {}
		entry.code, entry.author = script.code, script.author
		entry.description = (script.description or (before and before.description) or ""):sub(1, MAX_DESCRIPTION)
		entry.usedAt = entry.usedAt or os.time()
		saved[script.name] = entry
		return write(saved)
	end

	---@param name string
	---@param isEnabled boolean
	---@return string? err
	function Library.SetEnabled(name, isEnabled)
		local saved = read()
		if not toScript(name, saved[name]) then
			return "There is no script " .. name
		end
		saved[name] = saved[name] or {}
		saved[name].isEnabled = isEnabled
		return write(saved)
	end

	---@param name string
	---@param newName string
	---@return string? err
	function Library.Rename(name, newName)
		local err = Library.CheckName(newName)
		local saved = read()
		if err then
			return err
		elseif original[name] then
			return "A script of the game keeps its name"
		elseif toScript(newName, saved[newName]) then
			return "There is a script " .. newName .. " already"
		end
		saved[newName], saved[name] = saved[name], nil
		return write(saved)
	end

	---Removes a script. One of the game goes back to how it came.
	---@param name string
	---@return string? err
	function Library.Delete(name)
		local saved = read()
		saved[name] = nil
		return write(saved)
	end

	---@param changes table<string, table<string, integer>> what to add to fields of the records, by name
	---@return string? err
	function Library.AddRecords(changes)
		local saved = read()
		for name, fields in pairs(changes) do
			if toScript(name, saved[name]) then -- or it was deleted meanwhile
				local entry = saved[name] or {}
				entry.record = entry.record or {}
				for field, change in pairs(fields) do
					entry.record[field] = (entry.record[field] or 0) + change
				end
				entry.usedAt = os.time()
				saved[name] = entry
			end
		end
		return write(saved)
	end

	return Library
end
