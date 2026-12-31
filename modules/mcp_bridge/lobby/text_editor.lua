-- The text, cursor and selection of a box with several lines, apart from the screen. The lobby's own EditBox can only
-- edit one line.

---@class McpTextLine
---@field start integer the position before its first character
---@field stop integer the position after its last one, which can be a space that the line was broken at
---@field isBroken boolean whether the text goes on in the next line without a line break

---@class McpTextEditor
---@field text string
---@field cursor integer bytes before the cursor
---@field anchor integer? the other end of the selection
---@field lines McpTextLine[]
---@field private getWidth fun(text: string): number
---@field private width number of the box
---@field private wantedX number? where the cursor stays while it moves up and down
local TextEditor = {}
TextEditor.__index = TextEditor

---@param getWidth fun(text: string): number
---@param width number
---@return McpTextEditor
function TextEditor.new(getWidth, width)
	local self = setmetatable({ getWidth = getWidth, width = width, text = "", cursor = 0, lines = {} }, TextEditor)
	self:wrap()
	return self
end

---@param text string
---@return string text without what would change colours or show as a box
local function clean(text)
	return (text:gsub("\r\n?", "\n"):gsub("\t", "    "):gsub("[%z\1-\9\11-\31\127\255]", ""))
end

---@param byte integer?
---@return boolean
local function isInsideCharacter(byte)
	return byte ~= nil and byte >= 128 and byte < 192
end

---@param position integer
---@return integer
function TextEditor:before(position)
	repeat
		position = position - 1
	until position <= 0 or not isInsideCharacter(self.text:byte(position + 1))
	return math.max(position, 0)
end

---@param position integer
---@return integer
function TextEditor:after(position)
	repeat
		position = position + 1
	until position >= #self.text or not isInsideCharacter(self.text:byte(position + 1))
	return math.min(position, #self.text)
end

---@private
---@param start integer
---@param stop integer
---@return integer stop of as much as fits in one line, and at least one character
function TextEditor:fit(start, stop)
	local best = start
	local position = start
	while position < stop do
		-- word by word, each with the spaces after it, which may stick out
		local _, wordStop = self.text:find("^[^ \n]* *", position + 1)
		local word = self.text:sub(position + 1, wordStop):match("^[^ ]*")
		if self.getWidth(self.text:sub(start + 1, position + #word)) > self.width then
			break
		end
		position = math.min(wordStop, stop)
		best = position
	end
	if best > start or start == stop then
		return best
	end
	-- a word that is wider than the box
	position = self:after(start)
	while position < stop and self.getWidth(self.text:sub(start + 1, self:after(position))) <= self.width do
		position = self:after(position)
	end
	return position
end

---@param width number?
function TextEditor:wrap(width)
	self.width = width or self.width
	self.lines = {}
	local start = 0
	repeat
		local lineBreak = self.text:find("\n", start + 1, true)
		local paragraphStop = lineBreak and lineBreak - 1 or #self.text
		repeat
			local stop = self:fit(start, paragraphStop)
			self.lines[#self.lines + 1] = { start = start, stop = stop, isBroken = stop < paragraphStop }
			start = stop
		until start >= paragraphStop
		start = paragraphStop + 1
	until not lineBreak
end

---@param position integer
---@return integer index of its line
---@return number x
function TextEditor:locate(position)
	local index = 1
	for i, line in ipairs(self.lines) do
		if line.start <= position then
			index = i
		end
	end
	return index, self.getWidth(self.text:sub(self.lines[index].start + 1, position))
end

---@param index integer of a line
---@param x number
---@return integer position the nearest in the line
function TextEditor:find(index, x)
	local line = self.lines[math.max(1, math.min(index, #self.lines))]
	local last = line.isBroken and self:before(line.stop) or line.stop -- its end counts as the start of the next line
	local position, positionX = line.start, 0
	while position < last do
		local nextPosition = self:after(position)
		local nextX = self.getWidth(self.text:sub(line.start + 1, nextPosition))
		if x < (positionX + nextX) / 2 then
			break
		end
		position, positionX = nextPosition, nextX
	end
	return position
end

---@param position integer
---@param isSelecting boolean?
function TextEditor:setCursor(position, isSelecting)
	if isSelecting then
		self.anchor = self.anchor or self.cursor
	else
		self.anchor = nil
	end
	self.cursor = position
	self.wantedX = nil
end

---@return integer? start nil if nothing is selected
---@return integer? stop
function TextEditor:getSelection()
	if self.anchor and self.anchor ~= self.cursor then
		return math.min(self.anchor, self.cursor), math.max(self.anchor, self.cursor)
	end
end

---@return string
function TextEditor:getSelectedText()
	local start, stop = self:getSelection()
	return start and self.text:sub(start + 1, stop) or ""
end

function TextEditor:selectAll()
	self:setCursor(0)
	self:setCursor(#self.text, true)
end

---@param text string
function TextEditor:setText(text)
	self.text = clean(text)
	self:setCursor(0)
	self:wrap()
end

---@private
---@param start integer
---@param stop integer
---@param text string
function TextEditor:replace(start, stop, text)
	self.text = self.text:sub(1, start) .. text .. self.text:sub(stop + 1)
	self:setCursor(start + #text)
	self:wrap()
end

---Puts the text at the cursor, or in place of the selection.
---@param text string
function TextEditor:insert(text)
	local start, stop = self:getSelection()
	self:replace(start or self.cursor, stop or self.cursor, clean(text))
end

---Deletes the selection, or else from the cursor to where the move leads.
---@param move string
function TextEditor:delete(move)
	local start, stop = self:getSelection()
	if not start then
		local target = self:getTarget(move)
		start, stop = math.min(target, self.cursor), math.max(target, self.cursor)
	end
	self:replace(start, stop, "")
end

---@private
---@param move string
---@return integer position
function TextEditor:getTarget(move)
	local cursor = self.cursor
	if move == "left" then
		return self:before(cursor)
	elseif move == "right" then
		return self:after(cursor)
	elseif move == "wordLeft" then
		return #self.text:sub(1, cursor):gsub("%s+$", ""):gsub("[^%s]+$", "")
	elseif move == "wordRight" then
		local _, stop = self.text:find("^[^%s]*%s*", cursor + 1)
		return stop
	elseif move == "start" then
		return 0
	elseif move == "stop" then
		return #self.text
	end
	local index = self:locate(cursor)
	local line = self.lines[index]
	if move == "home" then
		return line.start
	end
	return line.isBroken and self:before(line.stop) or line.stop
end

---@param move "left"|"right"|"wordLeft"|"wordRight"|"home"|"end"|"start"|"stop"
---@param isSelecting boolean?
function TextEditor:move(move, isSelecting)
	local start, stop = self:getSelection()
	if start and not isSelecting and (move == "left" or move == "right") then
		self:setCursor(move == "left" and start or stop) -- the selection's end is where the cursor goes
	else
		self:setCursor(self:getTarget(move), isSelecting)
	end
end

---@param count integer of lines, negative for up
---@param isSelecting boolean?
function TextEditor:moveLines(count, isSelecting)
	local index, x = self:locate(self.cursor)
	x = self.wantedX or x
	local target = index + count
	if target < 1 then
		self:setCursor(0, isSelecting)
	elseif target > #self.lines then
		self:setCursor(#self.text, isSelecting)
	else
		self:setCursor(self:find(target, x), isSelecting)
	end
	self.wantedX = x
end

return TextEditor
