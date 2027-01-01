-- The lobby's window with the scripts that AIs may run in a match: what each does, how it did, and its code to edit.

local ScriptLibrary = VFS.Include("LuaMenu/mcp_bridge/library.lua", nil, VFS.RAW)
local readyMade = VFS.Include("LuaMenu/mcp_bridge/ready_made.lua", nil, VFS.RAW)
local TextArea = VFS.Include("LuaMenu/mcp_bridge/text_area.lua", nil, VFS.RAW)

local LIST_WIDTH = 300
local ROW_HEIGHT = 52
local HELP = "AIs can run these by name in a match. They also add scripts here that they write, if you let them."
local NEW_CODE = [[
-- my_units() are the units of the group that runs this
while #my_units() > 0 do
  wait(1)
end
]]
local AUTHORS = { game = "Comes with the game", ai = "Written by an AI", player = "Written or changed by you" }
local OFF_COLOR = "\255\150\150\150"
local ERROR_COLOR = "\255\255\150\110"

local ScriptsWindow = {}

---@param script McpLibraryScript
---@return string
local function describeRecord(script)
	local record = script.record
	if record.runs == 0 then
		return "Not used yet"
	end
	local text = ("%d won, %d lost"):format(record.won, record.lost)
	if record.failed > 0 then
		text = text .. (", %d of %d runs failed"):format(record.failed, record.runs)
	end
	return text
end

---@param script McpLibraryScript
---@return string
local function describe(script)
	local record = script.record
	local text = AUTHORS[script.author] .. ". " .. describeRecord(script)
	if record.runs > 0 then
		text = text
			.. (". Matches: %d. Metal destroyed: %d, lost: %d"):format(record.matches, record.destroyed, record.losses)
	end
	return text .. "."
end

---@param tools { openDialog: function, addButton: function }
---@param onClose fun()?
function ScriptsWindow.Show(tools, onClose)
	local Chili, Configuration = WG.Chili, WG.Chobby.Configuration
	local library = ScriptLibrary(readyMade)
	local dialog, close = tools.openDialog(1100, 720, onClose)
	local selected ---@type string? name, nil for a new script
	local deleting ---@type string? name of the script that the next press deletes
	local show ---@type fun(name: string?)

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
	addText(15, 15, 30, 3, "Scripts for AIs")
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
	local function addBox(y, label)
		addText(left, y + 6, 20, 2, label)
		return Chili.EditBox:New(TextArea.WithPointer({
			x = left + 120,
			right = 10,
			y = y,
			height = 30,
			text = "",
			objectOverrideFont = Configuration:GetFont(2),
			parent = dialog,
		}))
	end
	local nameBox = addBox(80, "Name")
	local descriptionBox = addBox(115, "What it does")
	local about = addText(left, 155, 20, 1, "")
	local enabledBox = Chili.Checkbox:New({
		x = left,
		width = 300,
		y = 178,
		height = 26,
		boxalign = "right",
		boxsize = 20,
		caption = "AIs may run this script",
		checked = true,
		objectOverrideFont = Configuration:GetFont(2),
		parent = dialog,
	})
	local area = TextArea.New({
		x = left,
		right = 10,
		y = 212,
		bottom = 80,
		padding = { 8, 6, 6, 6 },
		objectOverrideFont = Configuration:GetFont(1),
		parent = dialog,
	})

	---@param err string?
	local function tell(err)
		about:SetText(err and ERROR_COLOR .. err or "")
	end

	local function fillList()
		list:ClearChildren()
		for i, script in ipairs(library.List()) do
			local color = (script.isEnabled or script.name == selected) and "" or OFF_COLOR
			local detail = script.isEnabled and describeRecord(script) or "Turned off"
			Chili.Button:New({
				x = 0,
				right = 0,
				y = (i - 1) * ROW_HEIGHT,
				height = ROW_HEIGHT - 4,
				caption = color .. script.name .. "\n" .. color .. detail,
				classname = script.name == selected and "action_button" or "option_button",
				objectOverrideFont = Configuration:GetFont(1),
				tooltip = script.description,
				OnClick = {
					function()
						show(script.name)
					end,
				},
				parent = list,
			})
		end
	end

	show = function(name)
		local script = name and library.Get(name)
		selected, deleting = script and name or nil, nil
		nameBox:SetText(script and script.name or "")
		descriptionBox:SetText(script and script.description or "")
		about:SetText(script and describe(script) or "A new script. Give it a name, then save it.")
		if enabledBox.checked ~= (not script or script.isEnabled) then
			enabledBox:Toggle()
		end
		area:SetValue(script and script.code or NEW_CODE)
		fillList()
	end

	local function save()
		local name = nameBox.text:match("^%s*(.-)%s*$")
		local err
		if name ~= selected then
			err = library.CheckName(name) or library.Get(name) and "There is a script " .. name .. " already"
			if not err and selected then
				err = library.Rename(selected, name)
			end
			if err then
				return tell(err)
			end
		end
		selected = library.Get(name) and name or nil
		err = library.Save({
			name = name,
			description = descriptionBox.text,
			code = area:GetValue(),
			author = "player",
		})
		local script = library.Get(name)
		if not err and script and script.isEnabled ~= enabledBox.checked then
			err = library.SetEnabled(name, enabledBox.checked)
		end
		if err then
			return tell(err)
		end
		show(name)
		local _, mistake = loadstring(area:GetValue(), "=line")
		if mistake then
			tell("Saved, but this does not run yet: " .. mistake)
		else
			about:SetText("Saved. " .. about.text)
		end
	end

	local function delete()
		local script = selected and library.Get(selected)
		if not script then
			return show(nil)
		elseif deleting ~= selected then
			deleting = selected
			return tell(
				script.isReadyMade and "Press again to undo all changes to this script and forget its record."
					or "Press again to delete this script for good."
			)
		end
		local err = library.Delete(script.name)
		if err then
			return tell(err)
		end
		show(script.isReadyMade and script.name or nil)
	end

	tools.addButton(dialog, "0%", "22%", "Save", "action_button", save)
	tools.addButton(dialog, "23%", "22%", "New script", "option_button", function()
		show(nil)
	end)
	tools.addButton(dialog, "46%", "26%", "Delete or reset", "option_button", delete)
	tools.addButton(dialog, "76%", "24%", onClose and "Back" or "Close", "negative_button", close)
	local first = library.List()[1]
	show(first and first.name)
end

return ScriptsWindow
