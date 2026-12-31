-- What a client is for: the text that tells it how to behave, for the player's own helper and for each AI. The player can
-- edit it in the lobby. The lobby and the match both read the saved texts from the engine's settings. An AI with a text of
-- its own has it in its options instead.

local Instructions = {}

---@alias McpRole "helper"|"ai"

local SETTINGS = { helper = "MCPPlayerInstructions", ai = "MCPAiInstructions" } ---@type table<McpRole, string>
local PIECE_LENGTH = 400 -- the engine cuts a setting off after about 500 characters

local DEFAULTS = { ---@type table<McpRole, string>
	helper = [[
You are the player's assistant. You carry out their orders, on units that they command too.
Do what the player asks in this chat and nothing more. Do not build, attack or spend on your own initiative.
If an order can be read in more than one way, pick the likely one. Ask first only if a mistake would cost a lot.
When an order is given, say what you did in one short sentence and end your turn, so that the player can write again.
If the player hands you a lasting job, such as the economy, keep at it with wait_for_update until they say stop.
If you notice a danger or a chance, mention it in one sentence, and leave the decision to the player.
Before the match starts, say that you are ready, then call wait_for_update again and again until a game_start event.
Say that the match has started, and end your turn.]],
	ai = [[
You play this AI on your own, and you play to win. Do not ask the player what to do.
When the match starts, do what the update says: check your planned opening, or give your first orders at once.
In the same step, call get_guide, get_map and list_teams. Then follow the guide.
Whenever you order a factory, say in then_produce what it makes first, so that it never stands idle.
Keep all units busy by queueing several orders at once: for an army too, what it does after it arrives or has won.
Take few steps: make calls that do not need each other side by side, and give all orders in one call with then_wait.
Leave what must happen fast or again and again to set_group: a group follows its standing orders without you.
When a fight decides much, steer it yourself: set_updates with micro_seconds, then short orders with then_wait.
For what no standing order does, run a script for a group: see list_scripts, or write one with run_script.
Whenever you have nothing left to do, wait for the next update. Keep going until a game_over event.
Then say how the match went, and wait for the next match with wait_for_update.
Before the match starts, plan your opening with plan_opening. Then wait for the match with wait_for_update.]],
}

---The text in characters that settings and start scripts keep as they are.
---@param text string
---@return string
function Instructions.Encode(text)
	local encoded = text:gsub("[^%w .,]", function(character)
		return ("%%%02X"):format(character:byte())
	end)
	return (encoded:gsub(" ", "+")) -- a space at an end would be lost
end

---@param encoded string
---@return string
function Instructions.Decode(encoded)
	return (encoded:gsub("+", " "):gsub("%%(%x%x)", function(digits)
		return string.char(tonumber(digits, 16))
	end))
end

---@param role McpRole
---@return string
function Instructions.GetDefault(role)
	return DEFAULTS[role]
end

---@param role McpRole
---@return string encoded
local function getSaved(role)
	local pieces = {}
	repeat
		local piece = Spring.GetConfigString(SETTINGS[role] .. #pieces + 1, "")
		pieces[#pieces + 1] = piece
	until piece == ""
	return table.concat(pieces)
end

---@param role McpRole
---@param own string? encoded, what one AI has for itself
---@return string
function Instructions.Get(role, own)
	local encoded = own or getSaved(role)
	return encoded ~= "" and Instructions.Decode(encoded) or DEFAULTS[role]
end

---Saves the text for the player's helper, or for each AI without one of its own.
---@param role McpRole
---@param text string empty for the default
function Instructions.Save(role, text)
	-- The default is not saved, so that a later version of the game can improve it.
	local encoded = text ~= DEFAULTS[role] and Instructions.Encode(text) or ""
	local count = math.ceil(#encoded / PIECE_LENGTH)
	for i = 1, count + 1 do -- the last is empty, and ends the text
		local piece = encoded:sub((i - 1) * PIECE_LENGTH + 1, i * PIECE_LENGTH)
		Spring.SetConfigString(SETTINGS[role] .. i, piece)
	end
end

return Instructions
