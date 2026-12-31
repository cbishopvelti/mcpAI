-- The lobby's window with the lessons that AIs take from one match to the next: the player can read, edit, add, turn off
-- and delete them.

local OpenLessons = VFS.Include("LuaMenu/mcp_bridge/lessons.lua", nil, VFS.RAW)
local TextArea = VFS.Include("LuaMenu/mcp_bridge/text_area.lua", nil, VFS.RAW)

local LIST_WIDTH = 420
local ROW_HEIGHT = 58
local ROW_LETTERS = 46 -- of each of a row's two lines
local HELP = "AIs write down here what a match taught them, and read it when they get their team in the next one."
local EMPTY = "There are no lessons yet. An AI may add some at the end of a match, and you can write your own."
local NEW = "A new lesson: one or two sentences on what to do differently, for any map."
local AUTHORS = {
	ai = "Written by an AI, which may improve or remove it.",
	player = "Written or changed by you, so AIs can't change it.",
}
local OFF_COLOR = "\255\150\150\150"
local ERROR_COLOR = "\255\255\150\110"

local LessonsWindow = {}

---The start of a lesson on two lines, cut between words.
---@param text string
---@return string first
---@return string second
local function toLines(text)
	local lines = { "", "" }
	local i = 1
	for word in text:gmatch("%S+") do
		if lines[i] ~= "" and #lines[i] + #word >= ROW_LETTERS then
			if i == 2 then
				lines[2] = lines[2] .. "..."
				break
			end
			i = 2
		end
		lines[i] = lines[i] .. (lines[i] ~= "" and " " or "") .. word
	end
	return lines[1], lines[2]
end

---@param tools { openDialog: function, addButton: function }
---@param isZeroK boolean
---@param onClose fun()?
function LessonsWindow.Show(tools, isZeroK, onClose)
	local Chili, Configuration = WG.Chili, WG.Chobby.Configuration
	local lessons = OpenLessons(isZeroK)
	local dialog, close = tools.openDialog(1000, 640, onClose)
	local selected ---@type integer? ID, nil for a new lesson
	local isDeleting = false -- whether the next press deletes it
	local show ---@type fun(id: integer?, note: string?)

	local function addText(x, y, height, font, text)
		return Chili.TextBox:New({
			x = x,
			right = 15,
			y = y,
			height = height,
			objectOverrideFont = Configuration:GetFont(font),
			text = text,
			parent = dialog,
		})
	end
	addText(15, 15, 30, 3, "Lessons for AIs")
	addText(15, 48, 20, 1, HELP)
	local list = Chili.ScrollPanel:New({
		x = 10,
		width = LIST_WIDTH,
		y = 80,
		bottom = 80,
		horizontalScrollbar = false,
		parent = dialog,
	})
	local left = LIST_WIDTH + 25
	local about = addText(left, 85, 40, 1, "")
	local enabledBox = Chili.Checkbox:New({
		x = left,
		width = 300,
		y = 128,
		height = 26,
		boxalign = "right",
		boxsize = 20,
		caption = "AIs read this lesson",
		checked = true,
		objectOverrideFont = Configuration:GetFont(2),
		parent = dialog,
	})
	local area = TextArea.New({
		x = left,
		right = 10,
		y = 164,
		bottom = 80,
		padding = { 8, 6, 6, 6 },
		objectOverrideFont = Configuration:GetFont(2),
		parent = dialog,
	})

	---@param err string
	local function tell(err)
		about:SetText(ERROR_COLOR .. err)
	end

	---@param rows McpLesson[]
	local function fillList(rows)
		list:ClearChildren()
		for i, lesson in ipairs(rows) do
			local color = (lesson.isEnabled or lesson.id == selected) and "" or OFF_COLOR
			local first, second = toLines(lesson.text)
			local button = Chili.Button:New({
				x = 0,
				right = 0,
				y = (i - 1) * ROW_HEIGHT,
				height = ROW_HEIGHT - 4,
				caption = "",
				classname = lesson.id == selected and "action_button" or "option_button",
				tooltip = lesson.text .. (lesson.isEnabled and "" or "\n\nTurned off"),
				OnClick = {
					function()
						show(lesson.id)
					end,
				},
				parent = list,
			})
			Chili.TextBox:New({ -- a caption of two lines would not stand in the middle
				x = 8,
				right = 4,
				y = second == "" and 12 or 4,
				height = ROW_HEIGHT - 12,
				objectOverrideFont = Configuration:GetFont(1),
				text = color .. first .. "\n" .. color .. second,
				parent = button,
			})
		end
	end

	show = function(id, note)
		local rows = lessons.List()
		local lesson = id and lessons.Get(id)
		selected, isDeleting = lesson and id or nil, false
		about:SetText((note or "") .. (lesson and AUTHORS[lesson.author] or rows[1] and NEW or EMPTY))
		if enabledBox.checked ~= (not lesson or lesson.isEnabled) then
			enabledBox:Toggle()
		end
		area:SetValue(lesson and lesson.text or "")
		fillList(rows)
	end

	local function save()
		local id, err = lessons.Save(selected, area:GetValue(), enabledBox.checked)
		if not id then
			return tell(err .. ".")
		end
		show(id, "Saved. ")
	end

	local function delete()
		if not selected then
			return show(nil)
		elseif not isDeleting then
			isDeleting = true
			return tell("Press again to delete this lesson for good.")
		end
		local err = lessons.Delete(selected)
		if err then
			return tell(err)
		end
		local first = lessons.List()[1]
		show(first and first.id)
	end

	tools.addButton(dialog, "0%", "22%", "Save", "action_button", save)
	tools.addButton(dialog, "23%", "22%", "New lesson", "option_button", function()
		show(nil)
	end)
	tools.addButton(dialog, "46%", "22%", "Delete", "option_button", delete)
	tools.addButton(dialog, "76%", "24%", onClose and "Back" or "Close", "negative_button", close)
	local first = lessons.List()[1]
	show(first and first.id)
end

return LessonsWindow
