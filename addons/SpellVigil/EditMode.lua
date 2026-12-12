local _, ns = ...

---------------------------------------------------------------------------
-- The alert frame in HUD Edit Mode
---------------------------------------------------------------------------
-- While HUD Edit Mode is open, Spell Vigil's alert frame shows sample icons and
-- the Edit Mode selection box (the same nine-slice art Blizzard's systems use,
-- EditModeSystemTemplates). Drag it to move it; click it for a settings dialog
-- built like Blizzard's EditModeSystemSettingsDialog: translucent dialog border,
-- 100 px labels, stepper sliders and dropdowns.
--
-- Nothing here registers with Blizzard's Edit Mode or calls into it: an addon
-- that adds itself to EditModeManagerFrame's systems taints Edit Mode (and the
-- action bars it moves). We only hook its OnShow / OnHide and SelectSystem.
-- Snapping and arrow-key nudging copy Blizzard's behavior (EditModeSystemMixin
-- OnDragStop / ProcessMovementKey, EditModeMagnetismManager) with our own code
-- that only reads Edit Mode's state; calling ApplyMagnetism on our frame would
-- write into it.

local TITLE = "Spell Vigil Alerts"
local HIGHLIGHT_KIT = "editmode-actionbar-highlight"
local SELECTED_KIT = "editmode-actionbar-selected"
local DIALOG_W = 370
local ROW_H = 32
local ROW_GAP = 2
local LABEL_W = 100

-- Atlas layout of the Edit Mode selection box (EditModeSystemSelectionLayout).
local SELECTION_LAYOUT = {
	["TopRightCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = 8, y = 8 },
	["TopLeftCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = -8, y = 8 },
	["BottomLeftCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = -8, y = -8 },
	["BottomRightCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = 8, y = -8 },
	["TopEdge"] = { atlas = "_%s-NineSlice-EdgeTop" },
	["BottomEdge"] = { atlas = "_%s-NineSlice-EdgeBottom" },
	["LeftEdge"] = { atlas = "!%s-NineSlice-EdgeLeft" },
	["RightEdge"] = { atlas = "!%s-NineSlice-EdgeRight" },
	["Center"] = { atlas = "%s-NineSlice-Center", x = -8, y = 8, x1 = 8, y1 = -8 },
}

local selection, dialog
local selected = false
local rows = {}

local function Layout() return ns.db.alertLayout end

local function ApplyKit(frame, kit)
	if NineSliceUtil and NineSliceUtil.ApplyLayout then
		local ok, err = pcall(NineSliceUtil.ApplyLayout, frame, SELECTION_LAYOUT, kit)
		if not ok then ns.SetError("edit mode art", err) end
	end
end

-- ApplyAlertLayout calls ns.OnAlertLayoutChanged, which refreshes the rows.
local function Changed()
	ns.ApplyAlertLayout()
end

---------------------------------------------------------------------------
-- Snap and nudge
---------------------------------------------------------------------------
local function SnapEnabled()
	local m = EditModeManagerFrame
	if not m then return false end
	if m.IsSnapEnabled then
		local ok, on = pcall(m.IsSnapEnabled, m)
		if ok then return on and true or false end
	end
	return m.snapEnabled and true or false
end

-- left, right, bottom, top in UIParent units.
local function HolderSides()
	local holder = ns.GetAlertHolder()
	local left, bottom, w, h = holder:GetRect()
	if not left then return end
	local scale = holder:GetScale()
	return left * scale, (left + w) * scale, bottom * scale, (bottom + h) * scale
end

local function FrameSides(f)
	if not (f and f.GetScaledSelectionSides and f.IsVisible) then return end
	local okVisible, visible = pcall(f.IsVisible, f)
	if not (okVisible and visible) then return end
	local ok, left, right, bottom, top = pcall(f.GetScaledSelectionSides, f)
	if ok and left and right and bottom and top then return left, right, bottom, top end
end

-- Moves the alert frame by dx, dy UIParent units and saves the spot.
local function MoveBy(dx, dy)
	ns.RecordAlertPosition()
	local l = Layout()
	if not (l.x and l.y) then return end
	l.x, l.y = l.x + dx, l.y + dy
	ns.ApplyAlertLayout()
	ns.RecordAlertPosition()  -- keep what clamping to the screen left of it
end

-- After a drag, with Snap To Elements on: snaps an edge or the center to the
-- screen's edges and center, the grid lines (when the grid is shown) and the
-- other Edit Mode frames, within Blizzard's magnetism range.
local function SnapHolder()
	if not SnapEnabled() then return end
	local L, R, B, T = HolderSides()
	if not L then return end
	local CX, CY = (L + R) / 2, (B + T) / 2
	local mm = EditModeMagnetismManager
	local range = ((mm and tonumber(mm.magnetismRange)) or 8) / UIParent:GetEffectiveScale()
	local bestX, bestY
	local function TryX(d) if math.abs(d) <= range and (not bestX or math.abs(d) < math.abs(bestX)) then bestX = d end end
	local function TryY(d) if math.abs(d) <= range and (not bestY or math.abs(d) < math.abs(bestY)) then bestY = d end end

	-- The screen: sides, and center (our center or either side on it).
	local uw, uh = UIParent:GetWidth(), UIParent:GetHeight()
	TryX(0 - L) TryX(uw - R) TryX(uw / 2 - CX) TryX(uw / 2 - L) TryX(uw / 2 - R)
	TryY(0 - B) TryY(uh - T) TryY(uh / 2 - CY) TryY(uh / 2 - T) TryY(uh / 2 - B)

	-- Grid lines, registered while Edit Mode's grid is shown.
	local grid = mm and mm.magneticGridLines
	if type(grid) == "table" then
		for _, x in pairs(grid.vertical or {}) do TryX(x - L) TryX(x - R) TryX(x - CX) end
		for _, y in pairs(grid.horizontal or {}) do TryY(y - T) TryY(y - B) TryY(y - CY) end
	end

	-- Other Edit Mode frames: side by side, or above / below, and line up the edges.
	if mm and type(mm.magneticFrames) == "table" then
		for f in pairs(mm.magneticFrames) do
			local fl, fr, fb, ft = FrameSides(f)
			if fl then
				if fb < T and ft > B then  -- level with us: snap beside it
					TryX(fr - L) TryX(fl - R)
					TryY(ft - T) TryY(fb - B)
				end
				if fl < R and fr > L then  -- above or below us
					TryY(fb - T) TryY(ft - B)
					TryX(fl - L) TryX(fr - R)
				end
			end
		end
	end

	if bestX or bestY then MoveBy(bestX or 0, bestY or 0) end
end

-- Arrow keys while our settings are open: 1 unit, 10 with Shift (as Blizzard's).
local NUDGE = { UP = { 0, 1 }, DOWN = { 0, -1 }, LEFT = { -1, 0 }, RIGHT = { 1, 0 } }

-- Blizzard's dialog eats every key; ours passes on the ones it doesn't use
-- (movement, chat, key bindings). Propagation can't change in combat.
local HANDLED_KEYS = { UP = true, DOWN = true, LEFT = true, RIGHT = true, ESCAPE = true }

local function OnDialogKey(self, key)
	if not InCombatLockdown() and self.SetPropagateKeyboardInput then
		pcall(self.SetPropagateKeyboardInput, self, not HANDLED_KEYS[key])
	end
	local n = NUDGE[key]
	if n then
		local amount = IsShiftKeyDown() and 10 or 1
		MoveBy(n[1] * amount, n[2] * amount)
	elseif key == "ESCAPE" then
		ns.SelectAlertFrame(false)
	elseif key == "PRINTSCREEN" and Screenshot then
		Screenshot()
	end
end

---------------------------------------------------------------------------
-- Settings dialog
---------------------------------------------------------------------------
local function RowLabel(row, text)
	local l = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightMedium")
	l:SetSize(LABEL_W, ROW_H)
	l:SetJustifyH("LEFT")
	l:SetPoint("LEFT")
	if type(text) == "function" then
		row.LabelText = text
	else
		l:SetText(text)
	end
	row.Label = l
	return l
end

local function NewRow()
	local row = CreateFrame("Frame", nil, dialog)
	row:SetSize(DIALOG_W - 40, ROW_H)
	row:SetPoint("TOPLEFT", 20, -45 - #rows * (ROW_H + ROW_GAP))
	rows[#rows + 1] = row
	return row
end

-- choices() -> { { value, text }, ... }
local function DropdownRow(text, choices, get, set)
	local row = NewRow()
	local l = RowLabel(row, text)
	local dd = CreateFrame("DropdownButton", nil, row, "WowStyle1DropdownTemplate")
	dd:SetWidth(DIALOG_W - 40 - LABEL_W - 5)
	dd:SetPoint("LEFT", l, "RIGHT", 5, 0)
	dd:SetupMenu(function(_, root)
		for _, c in ipairs(choices()) do
			root:CreateRadio(c.text, function() return get() == c.value end, function()
				set(c.value)
				Changed()
			end)
		end
	end)
	row.Refresh = function() dd:GenerateMenu() end
end

local function SliderRow(text, minV, maxV, step, fmt, get, set)
	local row = NewRow()
	local l = RowLabel(row, text)
	local slider = CreateFrame("Frame", nil, row, "MinimalSliderWithSteppersTemplate")
	slider:SetSize(200, ROW_H)
	slider:SetPoint("LEFT", l, "RIGHT", 5, 0)
	local formatters = {}
	if MinimalSliderWithSteppersMixin and CreateMinimalSliderFormatter then
		formatters[MinimalSliderWithSteppersMixin.Label.Right] =
			CreateMinimalSliderFormatter(MinimalSliderWithSteppersMixin.Label.Right, fmt)
	end
	local refreshing = false
	slider:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
		if refreshing then return end
		value = math.floor(value / step + 0.5) * step
		if value ~= get() then
			set(value)
			row.busy = true  -- don't re-Init the slider that is being dragged
			Changed()
			row.busy = false
		end
	end, row)
	row.Refresh = function()
		if row.LabelText then l:SetText(row.LabelText()) end
		if row.busy then return end
		refreshing = true
		slider:Init(get(), minV, maxV, (maxV - minV) / step, formatters)
		refreshing = false
	end
end

local function CheckRow(text, get, set)
	local row = NewRow()
	-- Same check box art as EditModeSettingCheckboxTemplate.
	local cb = CreateFrame("CheckButton", nil, row)
	cb:SetSize(32, 32)
	cb:SetPoint("LEFT", -5, 0)
	cb:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
	cb:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
	cb:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
	cb:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
	local l = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightMedium")
	l:SetPoint("LEFT", cb, "RIGHT", 0, 0)
	l:SetText(text)
	cb:SetScript("OnClick", function(self)
		set(self:GetChecked() and true or false)
		Changed()
	end)
	row.Refresh = function() cb:SetChecked(get() and true or false) end
end

local function SizeText(v) return ("%d%%"):format(v) end

local function BuildDialog()
	if not (MinimalSliderWithSteppersMixin and MinimalSliderWithSteppersMixin.Event
		and MinimalSliderWithSteppersMixin.Event.OnValueChanged) then
		error("the Edit Mode slider template isn't available on this client")
	end
	dialog = CreateFrame("Frame", "SpellVigilAlertSettingsDialog", UIParent)
	dialog:SetWidth(DIALOG_W)
	dialog:SetFrameStrata("DIALOG")
	dialog:SetFrameLevel(200)
	dialog:SetMovable(true)
	dialog:SetClampedToScreen(true)
	dialog:EnableMouse(true)
	dialog:RegisterForDrag("LeftButton")
	dialog:SetScript("OnDragStart", dialog.StartMoving)
	dialog:SetScript("OnDragStop", dialog.StopMovingOrSizing)
	-- Takes the keyboard like Blizzard's settings dialog: arrows move the frame.
	dialog:EnableKeyboard(true)
	dialog:SetScript("OnKeyDown", OnDialogKey)
	dialog:Hide()

	local border = CreateFrame("Frame", nil, dialog, "DialogBorderTranslucentTemplate")
	border:SetAllPoints()
	local title = dialog:CreateFontString(nil, "ARTWORK", "GameFontHighlightLarge")
	title:SetPoint("TOP", 0, -15)
	title:SetText(TITLE)
	local close = CreateFrame("Button", nil, dialog, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT")
	close:SetScript("OnClick", function() ns.SelectAlertFrame(false) end)

	local l = Layout
	DropdownRow("Orientation",
		function() return { { value = "H", text = "Horizontal" }, { value = "V", text = "Vertical" } } end,
		function() return l().orientation end,
		function(v)
			if l().orientation == v then return end
			l().orientation = v
			l().direction = (v == "V") and "DOWN" or "RIGHT"
			ns.RecordAlertPosition()  -- the grid's starting corner may have moved
		end)
	SliderRow(function() return l().orientation == "V" and "# Rows" or "# Columns" end, 1, 12, 1,
		function(v) return tostring(v) end,
		function() return l().columns end,
		function(v) l().columns = v end)
	DropdownRow("Icon Direction",
		function()
			if l().orientation == "V" then
				return { { value = "DOWN", text = "Down" }, { value = "UP", text = "Up" } }
			end
			return { { value = "RIGHT", text = "Right" }, { value = "LEFT", text = "Left" } }
		end,
		function() return l().direction end,
		function(v)
			if l().direction == v then return end
			l().direction = v
			ns.RecordAlertPosition()
		end)
	SliderRow("Icon Size", 50, 200, 10, SizeText,
		function() return l().size end,
		function(v) l().size = v end)
	SliderRow("Icon Padding", 0, 20, 1, function(v) return tostring(v) end,
		function() return l().padding end,
		function(v) l().padding = v end)
	SliderRow("Opacity", 20, 100, 5, SizeText,
		function() return l().opacity end,
		function(v) l().opacity = v end)
	CheckRow("Show Names", function() return l().names end, function(v) l().names = v end)

	local y = -45 - #rows * (ROW_H + ROW_GAP) - 12
	local reset = CreateFrame("Button", nil, dialog, "UIPanelButtonTemplate")
	reset:SetSize(DIALOG_W - 40, 26)
	reset:SetPoint("TOPLEFT", 20, y)
	reset:SetText(HUD_EDIT_MODE_RESET_POSITION or "Reset To Default Position")
	reset:SetScript("OnClick", function()
		l().x, l().y = nil, nil
		Changed()
	end)
	dialog:SetHeight(-y + 26 + 20)
end

local dialogFailed = false

local function OpenDialog()
	if dialogFailed then return end
	if not dialog then
		local ok, err = pcall(BuildDialog)
		if not ok then
			-- Don't keep a half-built dialog (or try again: the frame is named).
			ns.SetError("edit mode dialog", err)
			dialogFailed = true
			if dialog then dialog:Hide() end
			dialog, rows = nil, {}
			return
		end
	end
	for _, row in ipairs(rows) do row.Refresh() end
	if not dialog:IsShown() then
		dialog:ClearAllPoints()
		local holder = ns.GetAlertHolder()
		local right = holder:GetRight()
		local scale = holder:GetEffectiveScale() / UIParent:GetEffectiveScale()
		-- Beside the alert frame, on whichever side has room.
		if right and right * scale + DIALOG_W + 30 < UIParent:GetWidth() then
			dialog:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", right * scale + 20, holder:GetTop() * scale)
		else
			dialog:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", (holder:GetLeft() or 0) * scale - 20, (holder:GetTop() or 0) * scale)
		end
		dialog:Show()
	end
end

---------------------------------------------------------------------------
-- Selection box
---------------------------------------------------------------------------
local function UpdateLabel()
	selection.Label:SetText(selected and TITLE or (HUD_EDIT_MODE_INSTRUCTIONS_CLICK_TO_EDIT or "Click to Edit"))
	selection.Label:SetShown(selected or selection.hover or false)
end

function ns.SelectAlertFrame(on)
	if not selection then return end
	selected = on and true or false
	ApplyKit(selection, selected and SELECTED_KIT or HIGHLIGHT_KIT)
	UpdateLabel()
	if selected then
		OpenDialog()
	elseif dialog then
		dialog:Hide()
	end
end

local function BuildSelection()
	local holder = ns.GetAlertHolder()
	selection = CreateFrame("Frame", nil, holder, "NineSliceCodeTemplate")
	selection:SetAllPoints(holder)
	selection:SetIgnoreParentAlpha(true)
	selection:SetFrameLevel(holder:GetFrameLevel() + 50)
	selection:EnableMouse(true)
	selection:RegisterForDrag("LeftButton")

	selection.MouseOverHighlight = CreateFrame("Frame", nil, selection, "NineSliceCodeTemplate")
	selection.MouseOverHighlight:SetAllPoints()
	selection.MouseOverHighlight:SetAlpha(0.4)
	ApplyKit(selection.MouseOverHighlight, HIGHLIGHT_KIT)
	if selection.MouseOverHighlight.SetBlendMode then pcall(selection.MouseOverHighlight.SetBlendMode, selection.MouseOverHighlight, "ADD") end
	selection.MouseOverHighlight:Hide()

	selection.Label = selection:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
	selection.Label:SetAllPoints()
	selection.Label:SetIgnoreParentScale(true)
	selection.Label:Hide()

	selection:SetScript("OnMouseDown", function() ns.SelectAlertFrame(true) end)
	selection:SetScript("OnDragStart", function()
		ns.SelectAlertFrame(true)
		holder:StartMoving()
	end)
	selection:SetScript("OnDragStop", function()
		holder:StopMovingOrSizing()
		ns.RecordAlertPosition()
		ns.ApplyAlertLayout()
		local ok, err = pcall(SnapHolder)
		if not ok then ns.SetError("edit mode snap", err) end
	end)
	selection:SetScript("OnEnter", function(self)
		self.hover = true
		self.MouseOverHighlight:Show()
		UpdateLabel()
		if not selected then
			GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
			GameTooltip:SetText(TITLE)
			GameTooltip:Show()
		end
	end)
	selection:SetScript("OnLeave", function(self)
		self.hover = false
		self.MouseOverHighlight:Hide()
		UpdateLabel()
		GameTooltip:Hide()
	end)
	selection:Hide()
end

-- Shows the frame in Edit Mode only when the player ticked "Show the alert
-- frame in HUD Edit Mode" in Spell Vigil's Display tab (off by default). Like
-- Blizzard's element check boxes it doesn't change the alerts during play.
local function OnEditMode()
	local open = EditModeManagerFrame and EditModeManagerFrame:IsShown() or false
	if not selection then BuildSelection() end
	local shown = open and Layout().showInEditMode and true or false
	ns.SetAlertPreview(shown)
	ns.SelectAlertFrame(false)
	selection:SetShown(shown)
end

-- The Display tab's check box changed: show or hide the frame if Edit Mode is open.
function ns.RefreshEditMode()
	if not EditModeManagerFrame then return end
	local ok, err = pcall(OnEditMode)
	if not ok then ns.SetError("edit mode", err) end
end

function ns.SetupEditMode()
	if not EditModeManagerFrame then return end
	EditModeManagerFrame:HookScript("OnShow", function()
		local ok, err = pcall(OnEditMode)
		if not ok then ns.SetError("edit mode", err) end
	end)
	EditModeManagerFrame:HookScript("OnHide", function()
		local ok, err = pcall(OnEditMode)
		if not ok then ns.SetError("edit mode", err) end
	end)
	-- Selecting one of Blizzard's systems deselects ours, as Edit Mode does between systems.
	if EditModeManagerFrame.SelectSystem then
		hooksecurefunc(EditModeManagerFrame, "SelectSystem", function()
			if selected then ns.SelectAlertFrame(false) end
		end)
	end
end

-- Size, padding etc. changed: the selection box follows the frame by itself
-- (it's anchored to it); the dialog just needs fresh values.
function ns.OnAlertLayoutChanged()
	if dialog and dialog:IsShown() then
		for _, row in ipairs(rows) do row.Refresh() end
	end
end
