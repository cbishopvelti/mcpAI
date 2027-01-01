-- A box in the lobby for text of several lines. It is the lobby's EditBox, for its looks and its keyboard focus, with the
-- text left empty and an editor of its own.

local TextEditor = VFS.Include("LuaMenu/mcp_bridge/text_editor.lua", nil, VFS.RAW)

local WHEEL_LINES = 3
local BAR_WIDTH = 4
local NO_COLOR = { 0, 0, 0, 0 }
local POINTER = "McpText" -- the engine's name for the mouse pointer over text
local LARGE_SCREEN = 5000000 -- pixels, from where the lobby's own pointer is the larger one too

local TextArea = {}

local MOVES = { left = "left", right = "right", home = "home", ["end"] = "end" }
local CONTROL_MOVES = { left = "wordLeft", right = "wordRight", home = "start", ["end"] = "stop" }

---@param editor McpTextEditor
---@param key string
---@param mods table<string, boolean>
---@param pageLines integer
---@return boolean isKnown
local function pressKey(editor, key, mods, pageLines)
	local move = (mods.ctrl and CONTROL_MOVES or MOVES)[key]
	if move then
		editor:move(move, mods.shift)
	elseif key == "up" or key == "down" then
		editor:moveLines(key == "up" and -1 or 1, mods.shift)
	elseif key == "pageup" or key == "pagedown" then
		editor:moveLines(key == "pageup" and -pageLines or pageLines, mods.shift)
	elseif key == "enter" or key == "numpad_enter" then
		editor:insert("\n")
	elseif key == "backspace" then
		editor:delete(mods.ctrl and "wordLeft" or "left")
	elseif (key == "x" and mods.ctrl) or (key == "delete" and mods.shift) then
		if editor:getSelection() then
			Spring.SetClipboard(editor:getSelectedText())
			editor:insert("")
		end
	elseif key == "delete" then
		editor:delete(mods.ctrl and "wordRight" or "right")
	elseif (key == "c" or key == "insert") and mods.ctrl then
		if editor:getSelection() then
			Spring.SetClipboard(editor:getSelectedText())
		end
	elseif (key == "v" and mods.ctrl) or (key == "insert" and mods.shift) then
		editor:insert(Spring.GetClipboard() or "")
	elseif key == "a" and mods.ctrl then
		editor:selectAll()
	else
		return false
	end
	return true
end

local KEYS = {
	"left",
	"right",
	"up",
	"down",
	"home",
	"end",
	"pageup",
	"pagedown",
	"enter",
	"numpad_enter",
	"backspace",
	"delete",
	"insert",
	"a",
	"c",
	"v",
	"x",
}

local function showTextPointer()
	local width, height = Spring.GetScreenGeometry()
	local file = width * height > LARGE_SCREEN and "mcp_text_36" or "mcp_text_24"
	-- Assigned each time, since the engine forgets it after a match. Without the file the pointer would be invisible.
	if VFS.FileExists("anims/" .. file .. "_0.png", VFS.RAW) then
		Spring.AssignMouseCursor(POINTER, file, false)
		Spring.SetMouseCursor(POINTER)
	end
end

local function showNormalPointer()
	Spring.SetMouseCursor("cursornormal")
end

---Makes the mouse pointer a text cursor while it is over the box.
---@param settings table for an EditBox
---@return table settings the same ones
function TextArea.WithPointer(settings)
	settings.OnMouseOver = { showTextPointer }
	settings.OnMouseOut = { showNormalPointer }
	settings.OnDispose = { showNormalPointer } -- a window that closes under the mouse sends no OnMouseOut
	return settings
end

---@param settings table for the EditBox, with a font in `objectOverrideFont`
---@return table area with `GetValue()` and `SetValue(text)`
function TextArea.New(settings)
	local font = settings.objectOverrideFont
	local names = {} ---@type table<integer, string>
	for _, name in ipairs(KEYS) do
		names[Spring.GetKeyCode(name)] = name
	end
	settings.text = ""
	settings.hint = ""
	settings.cursorColor = NO_COLOR -- the box would draw its own at the start
	local area = WG.Chili.EditBox:New(TextArea.WithPointer(settings))
	local editor = TextEditor.new(function(text)
		return font:GetTextWidth(text)
	end, 1)
	local lineHeight = math.ceil(font:GetLineHeight() * 1.2)
	local firstLine = 1

	---@return integer
	local function countVisible()
		return math.max(1, math.floor(area.clientArea[4] / lineHeight))
	end

	---@param line integer
	local function scrollTo(line)
		firstLine = math.max(1, math.min(line, #editor.lines - countVisible() + 1))
	end

	local function showCursor()
		local line = editor:locate(editor.cursor)
		scrollTo(math.max(line - countVisible() + 1, math.min(line, firstLine)))
		area._interactedTime = Spring.GetTimer()
		area:Invalidate()
	end

	---@return integer position in the text
	local function getPosition(x, y)
		local left, top = area.clientArea[1], area.clientArea[2]
		return editor:find(firstLine + math.floor((y - top) / lineHeight), x - left)
	end

	function area:GetValue()
		return editor.text
	end

	function area:SetValue(text)
		editor:setText(text)
		showCursor()
	end

	local updateLayout = area.UpdateLayout
	function area:UpdateLayout(...)
		updateLayout(self, ...)
		editor:wrap(self.clientArea[3] - BAR_WIDTH)
		scrollTo(firstLine)
	end

	function area:KeyPress(key, mods)
		local name = names[key]
		if name and pressKey(editor, name, mods, countVisible()) then
			showCursor()
			return true
		end
		return not self.inedibleInput[key]
	end

	function area:TextInput(text)
		self.textEditing = ""
		if text then
			editor:insert(text)
			showCursor()
		end
		return self
	end

	function area:MouseDown(x, y, button)
		if button == 1 then
			editor:setCursor(getPosition(x, y), select(4, Spring.GetModKeyState()))
			showCursor()
		end
		return self
	end

	function area:MouseMove(x, y, _, _, button)
		if button == 1 then
			editor:setCursor(getPosition(x, y), true)
			showCursor()
		end
		return self
	end

	function area:MouseWheel(_, _, _, value)
		scrollTo(firstLine - value * WHEEL_LINES)
		self:Invalidate()
		return self
	end

	local drawBox = area.DrawControl
	function area:DrawControl()
		drawBox(self)
		local left, top, width = self.clientArea[1], self.clientArea[2], self.clientArea[3]
		local lastLine = math.min(#editor.lines, firstLine + countVisible() - 1)
		local start, stop = editor:getSelection()
		gl.Texture(0, false)
		if start and stop then
			gl.Color(self.selectionColor)
			for i = firstLine, lastLine do
				local line = editor.lines[i]
				if start <= line.stop and stop > line.start then
					local x1 = font:GetTextWidth(editor.text:sub(line.start + 1, math.max(start, line.start)))
					local x2 = font:GetTextWidth(editor.text:sub(line.start + 1, math.min(stop, line.stop)))
					local y = top + (i - firstLine) * lineHeight
					-- a selected line break shows as a narrow strip
					gl.Rect(left + x1, y, left + math.max(x2, x1 + 3), y + lineHeight)
				end
			end
		end
		if #editor.lines > countVisible() then
			local height = countVisible() * lineHeight
			local barTop = top + height * (firstLine - 1) / #editor.lines
			gl.Color(1, 1, 1, 0.35)
			gl.Rect(left + width - BAR_WIDTH, barTop, left + width, barTop + height * countVisible() / #editor.lines)
		end
		gl.Color(1, 1, 1, 1)
		for i = firstLine, lastLine do
			local line = editor.lines[i]
			font:Draw(editor.text:sub(line.start + 1, line.stop), left, top + (i - firstLine) * lineHeight)
		end
		local cursorLine, x = editor:locate(editor.cursor)
		local isShown = Spring.DiffTimers(Spring.GetTimer(), self._interactedTime) % 1 < 0.6
		if self.state.focused and isShown and cursorLine >= firstLine and cursorLine <= lastLine then
			local y = top + (cursorLine - firstLine) * lineHeight
			gl.Texture(0, false)
			gl.Color(1, 1, 1, 0.9)
			gl.Rect(left + x, y, left + x + 2, y + lineHeight)
			gl.Color(1, 1, 1, 1)
		end
	end

	area:UpdateLayout()
	return area
end

return TextArea
