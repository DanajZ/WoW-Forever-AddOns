local _, ns = ...

---------------------------------------------------------------------------
-- Alerts
---------------------------------------------------------------------------
-- Per-rule alerts that play when a reminder starts glowing, like the alerts of
-- Blizzard's Cooldown Settings (Blizzard_CooldownViewer/CooldownViewerAlert.lua):
--   sound   one of Cooldown Settings' sounds (Enum.CooldownViewerSound, read from
--           CooldownViewerSoundData), or text to speech reading the reminder's name
--   visual  an on-screen alert: the reminder's icon with one of Blizzard's visual
--           alerts around it (Marching Ants / Flash in five colors, from
--           Blizzard_VisualAlerts/VisualAlertTemplates.xml)
-- The on-screen frames are our own, built from Blizzard's templates; we never use
-- Blizzard's shared VisualAlertsManager pools, so nothing of theirs gets tainted.

local ALERT_SECONDS = 4     -- how long an on-screen alert stays
local FADE_SECONDS = 0.6
local SLOT = 45             -- action button size (ActionButtonTemplate)
local MAX_SLOTS = 24        -- icons at once; more firing reminders wait for a free one

local TTS = Enum and Enum.CooldownViewerSound and Enum.CooldownViewerSound.TextToSpeech
ns.TTS_SOUND = TTS

---------------------------------------------------------------------------
-- Sounds
---------------------------------------------------------------------------
-- Sound categories of Cooldown Settings that this client can't play (their
-- files aren't in WoW Forever's data): left out of the menu, and a saved one
-- counts as no sound. Keys are Enum.CooldownViewerSoundCategory names.
local UNPLAYABLE_CATEGORIES = { Short = true }

local soundInfo -- [soundEnum] = { soundKitID, text, category }

local function Lists()
	local out = {}
	if type(CooldownViewerSoundData) ~= "table" then return out end
	local enumName = {}
	for name, v in pairs(Enum.CooldownViewerSoundCategory or {}) do enumName[v] = name end
	for key, list in pairs(CooldownViewerSoundData) do
		local name = enumName[key]
		if type(list) == "table" and list[1] and not (name and UNPLAYABLE_CATEGORIES[name]) then
			out[#out + 1] = {
				key = key,
				text = (name and _G["COOLDOWN_VIEWER_SETTINGS_SOUND_ALERT_CATEGORY_" .. name:upper()]) or name or tostring(key),
				list = list,
			}
		end
	end
	table.sort(out, function(a, b) return a.key < b.key end)
	return out
end

local function SoundInfo(sound)
	if not soundInfo then
		-- Don't cache before Blizzard's sound list exists, or it stays empty all session.
		if type(CooldownViewerSoundData) ~= "table" then return nil end
		local info = {}
		for _, cat in ipairs(Lists()) do
			for _, v in ipairs(cat.list) do
				if v.soundEnum and v.soundKitID then info[v.soundEnum] = v end
			end
		end
		if next(info) == nil then return nil end
		soundInfo = info
	end
	return soundInfo[sound]
end

function ns.SoundsAvailable()
	return type(CooldownViewerSoundData) == "table" and TTS ~= nil
end

-- true if `sound` can be played here (text to speech, or a sound of a playable category).
function ns.IsSoundUsable(sound)
	if sound == nil then return false end
	if sound == TTS then return true end
	if not ns.SoundsAvailable() then return true end  -- can't tell: keep it
	return SoundInfo(sound) ~= nil
end

function ns.SoundText(sound)
	if sound == nil then return NONE or "None" end
	if sound == TTS then return COOLDOWN_VIEWER_SETTINGS_ALERT_LABEL_SOUND_TYPE_TEXT_TO_SPEECH or "Text to Speech" end
	local info = SoundInfo(sound)
	return info and info.text or (NONE or "None")
end

local function PlaySoundAlert(sound, label)
	if sound == TTS then
		if TextToSpeechFrame_PlayCooldownAlertMessage then
			local ok, err = pcall(TextToSpeechFrame_PlayCooldownAlertMessage, nil, label, true)
			if not ok then ns.SetError("text to speech", err) end
		end
		return
	end
	local info = SoundInfo(sound)
	if not info then return end
	if C_Sound and C_Sound.PlaySoundWithOptions then
		local ok = pcall(C_Sound.PlaySoundWithOptions, { soundKitID = info.soundKitID, uiSoundSubType = "Gameplay SFX" })
		if ok then return end
	end
	PlaySound(info.soundKitID, "SFX")
end
ns.PlaySoundAlert = PlaySoundAlert

-- Fills a menu with Cooldown Settings' sounds the client can play: "None", one
-- submenu per category, then text to speech. Like Blizzard's own menu
-- (CooldownViewerUtil.BuildSoundMenus), each sound has a speaker button that
-- plays a sample. isSelected(sound) / setSelected(sound).
function ns.BuildSoundMenu(root, isSelected, setSelected, spellName)
	root:CreateRadio(NONE or "None", function() return isSelected(nil) end, function() setSelected(nil) end)
	if not ns.SoundsAvailable() then
		root:CreateTitle("Cooldown Settings sounds aren't available on this client.")
		return
	end
	local addRadio = CooldownViewerUtil and CooldownViewerUtil.AddSoundAlertRadio
	local function Add(desc, data)
		if addRadio then
			local ok = pcall(addRadio, data, GenerateClosure(desc.CreateRadio, desc), isSelected, setSelected, false)
			if ok then return end
		end
		desc:CreateRadio(data.text, isSelected, setSelected, data.soundEnum)
	end
	for _, cat in ipairs(Lists()) do
		local sub = root:CreateButton(cat.text)
		for _, v in ipairs(cat.list) do
			if v.soundEnum and v.text then Add(sub, v) end
		end
	end
	Add(root, { text = ns.SoundText(TTS), soundEnum = TTS, spellName = spellName })
end

---------------------------------------------------------------------------
-- Visual alerts
---------------------------------------------------------------------------
function ns.VisualsAvailable()
	return VisualAlertData_ForEach ~= nil and VisualAlert_GetTypeTemplate ~= nil
end

-- Our own visual (not one of Blizzard's Enum.VisualAlertType values): the
-- spinning border Spell Vigil puts on action buttons (Glow.lua), in the
-- Display tab's color.
ns.VISUAL_GLOW = -1
local GLOW_TEXT = "Action bar border"

function ns.VisualText(visual)
	if visual == nil then return NONE or "None" end
	if visual == ns.VISUAL_GLOW then return GLOW_TEXT end
	local t = VisualAlert_GetTypeText and VisualAlert_GetTypeText(visual)
	return t or ("visual " .. tostring(visual))
end

-- Fills a menu: our action bar border first, then None, then Blizzard's
-- visual alert types.
function ns.BuildVisualMenu(root, isSelected, setSelected)
	local glow = root:CreateRadio(GLOW_TEXT, isSelected, setSelected, ns.VISUAL_GLOW)
	if glow and glow.SetTooltip then
		glow:SetTooltip(function(tooltip)
			GameTooltip_SetTitle(tooltip, GLOW_TEXT)
			GameTooltip_AddNormalLine(tooltip, "The same spinning border Spell Vigil puts on your action bar "
				.. "buttons, in the color set in the Display tab.")
		end)
	end
	root:CreateRadio(NONE or "None", function() return isSelected(nil) end, function() setSelected(nil) end)
	if not ns.VisualsAvailable() then
		root:CreateTitle("Visual alerts aren't available on this client.")
		return
	end
	VisualAlertData_ForEach(function(v)
		root:CreateRadio(v.text, isSelected, setSelected, v.enum)
	end)
end

---------------------------------------------------------------------------
-- On-screen alert frame
---------------------------------------------------------------------------
-- One frame of ours, laid out like Blizzard's cooldown viewers: a grid of
-- icons (action button art) with the reminder's name under each. Its look and
-- place are set in HUD Edit Mode (EditMode.lua) and saved in db.alertLayout:
--   orientation "H" | "V"     columns  icons per row (per column when vertical)
--   direction   "RIGHT" | "LEFT" (horizontal), "DOWN" | "UP" (vertical)
--   size        icon size in percent          padding  pixels between icons
--   opacity     percent                       names    show names under icons
--   x, y        where the grid's starting corner is, in UIParent pixels (nil = default)
local NAME_W = 90      -- cell width while names show
local NAME_H = 30      -- extra cell height for a two-line name
local PREVIEW_COUNT = 4

ns.ALERT_LAYOUT_DEFAULTS = {
	orientation = "H", columns = 6, direction = "RIGHT",
	size = 100, padding = 6, opacity = 100, names = true,
	showInEditMode = false,  -- the Spell Vigil Alerts check box under HUD Edit Mode
}

local holder
local slots = {}
local orderCounter = 0

local function Layout()
	local l = ns.db.alertLayout
	return l
end

-- The grid's starting corner for the current direction.
local function Corner(l)
	if l.direction == "LEFT" then return "TOPRIGHT" end
	if l.direction == "UP" then return "BOTTOMLEFT" end
	return "TOPLEFT"
end

local function CellSize(l)
	return (l.names and NAME_W or SLOT), SLOT + (l.names and NAME_H or 0)
end

-- Anchors the holder by its starting corner at the saved spot.
local function PlaceHolder()
	local l = Layout()
	local corner = Corner(l)
	local scale = holder:GetScale()
	holder:ClearAllPoints()
	if l.x and l.y then
		holder:SetPoint(corner, UIParent, "BOTTOMLEFT", l.x / scale, l.y / scale)
	else
		holder:SetPoint(corner, UIParent, "CENTER", -SLOT / scale, 180 / scale)
	end
end

-- Saves where the holder's starting corner is now (after a drag, or before a
-- direction change moves the corner). corner = the corner to record.
local function RecordPosition(corner)
	local left, right, top, bottom = holder:GetLeft(), holder:GetRight(), holder:GetTop(), holder:GetBottom()
	if not (left and top) then return end
	local scale = holder:GetScale()
	local l = Layout()
	l.x = ((corner == "TOPRIGHT") and right or left) * scale
	l.y = ((corner == "BOTTOMLEFT") and bottom or top) * scale
end
ns.RecordAlertPosition = function() if holder then RecordPosition(Corner(Layout())) end end

local function ShownSlots()
	local shown = {}
	for _, s in ipairs(slots) do
		if s:IsShown() then shown[#shown + 1] = s end
	end
	table.sort(shown, function(a, b) return a.order < b.order end)
	return shown
end

local function LayoutSlots()
	if not holder then return end
	local l = Layout()
	local cw, ch = CellSize(l)
	local pad = l.padding
	local cols = math.max(1, l.columns)
	local corner = Corner(l)
	local vertical = l.orientation == "V"
	local shown = ShownSlots()
	for i, s in ipairs(shown) do
		s:SetSize(cw, ch)
		s.Name:SetShown(l.names)
		local along, across = (i - 1) % cols, math.floor((i - 1) / cols)
		local col, row = along, across
		if vertical then col, row = across, along end
		local x, y = col * (cw + pad), row * (ch + pad)
		s:ClearAllPoints()
		if corner == "TOPRIGHT" then
			s:SetPoint("TOPRIGHT", holder, "TOPRIGHT", -x, -y)
		elseif corner == "BOTTOMLEFT" then
			s:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", x, y)
		else
			s:SetPoint("TOPLEFT", holder, "TOPLEFT", x, -y)
		end
	end
	local n = math.max(#shown, 1)
	local perLine, lines = math.min(n, cols), math.ceil(n / cols)
	local w, h = perLine, lines
	if vertical then w, h = lines, perLine end
	holder:SetSize(w * cw + (w - 1) * pad, h * ch + (h - 1) * pad)
end

-- Applies the saved look (size, opacity, ...) and place.
function ns.ApplyAlertLayout()
	if not holder then return end
	local l = Layout()
	holder:SetScale(math.max(0.3, (tonumber(l.size) or 100) / 100))
	holder:SetAlpha(math.max(0.1, (tonumber(l.opacity) or 100) / 100))
	PlaceHolder()
	LayoutSlots()
	if ns.OnAlertLayoutChanged then ns.OnAlertLayoutChanged() end
end

local function HideSlot(s)
	s.Fade:Stop()
	s:Hide()
	s:SetAlpha(1)
	if s.visualFrame then s.visualFrame:Hide() end
	if s.glowFallback then ns.SetGlow(s.Button, false) end
	s.visualFrame, s.glowFallback = nil, nil
	s.reminderID, s.visualType, s.preview = nil, nil, nil
	LayoutSlots()
end

local function CreateSlot()
	local s = CreateFrame("Frame", nil, holder)
	-- The icon, with action button art like ActionButtonTemplate.xml.
	local b = CreateFrame("Frame", nil, s)
	b:SetSize(SLOT, SLOT)
	b:SetPoint("TOP")
	s.Button = b
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAtlas("UI-HUD-ActionBar-IconFrame-Background")
	bg:SetAllPoints()
	s.Icon = b:CreateTexture(nil, "ARTWORK")
	s.Icon:SetAllPoints()
	local mask = b:CreateMaskTexture()
	mask:SetAtlas("UI-HUD-ActionBar-IconFrame-Mask", false)
	mask:SetAllPoints(s.Icon)
	s.Icon:AddMaskTexture(mask)
	local border = b:CreateTexture(nil, "OVERLAY")
	border:SetAtlas("UI-HUD-ActionBar-IconFrame")
	border:SetSize(SLOT + 1, SLOT)
	border:SetPoint("TOPLEFT")

	s.Name = s:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	s.Name:SetPoint("TOP", b, "BOTTOM", 0, -4)
	s.Name:SetWidth(NAME_W - 4)
	s.Name:SetMaxLines(2)

	s.visuals = {}  -- [template] = frame (false if it couldn't be made)

	s.Fade = s:CreateAnimationGroup()
	local a = s.Fade:CreateAnimation("Alpha")
	a:SetFromAlpha(1)
	a:SetToAlpha(0)
	a:SetStartDelay(ALERT_SECONDS)
	a:SetDuration(FADE_SECONDS)
	s.Fade:SetScript("OnFinished", function() HideSlot(s) end)
	s:Hide()
	return s
end

-- Blizzard's visual alert frame of `visual` type on slot s (nil if unavailable).
local function VisualFrame(s, visual)
	local template = VisualAlert_GetTypeTemplate and VisualAlert_GetTypeTemplate(visual)
	if not template then return nil end
	local f = s.visuals[template]
	if f == nil then
		local ok, frame = pcall(CreateFrame, "Frame", nil, s.Button, template)
		if ok and frame then
			-- We hide it ourselves; its own timer would hand it to Blizzard's manager.
			if frame.SetManualRelease then frame:SetManualRelease(true) else frame:SetScript("OnUpdate", nil) end
			-- Same anchors as VisualAlertMarchingAntsBaseMixin:GetAnchors() at scale 1.
			frame:SetPoint("TOPLEFT", s.Button, "TOPLEFT", -8, 8)
			frame:SetPoint("BOTTOMRIGHT", s.Button, "BOTTOMRIGHT", 9, -9)
			frame:SetFrameLevel(s.Button:GetFrameLevel() + 5)
			frame:Hide()
			f = frame
		else
			ns.SetError("visual alert", frame)
			f = false
		end
		s.visuals[template] = f
	end
	return f or nil
end

local function GetHolder()
	if holder then return holder end
	holder = CreateFrame("Frame", "SpellVigilAlertFrame", UIParent)
	-- Same strata as the action bars and Cooldown Manager: Blizzard's windows
	-- (Options, bags, map) draw over it.
	holder:SetFrameStrata("MEDIUM")
	holder:SetClampedToScreen(true)
	holder:SetMovable(true)
	holder:SetSize(SLOT, SLOT)
	ns.ApplyAlertLayout()
	return holder
end
ns.GetAlertHolder = GetHolder

-- Shows an alert slot: icon, name and the visual (nil visual = icon only).
-- keep = stays until taken down; else fades after a few seconds.
local function ShowSlot(label, icon, visual, keep)
	GetHolder()
	local s
	for _, slot in ipairs(slots) do
		-- Restart a test alert with the same name; lasting ones are left alone.
		if slot:IsShown() and slot.label == label and not slot.reminderID and not slot.preview then s = slot end
	end
	if not s then
		for _, slot in ipairs(slots) do
			if not slot:IsShown() then s = slot break end
		end
	end
	if not s and #slots < MAX_SLOTS then
		s = CreateSlot()
		slots[#slots + 1] = s
	end
	if not s then
		-- All in use. A test alert takes the oldest other test alert's place;
		-- lasting ones (reminders, Edit Mode samples) are never pushed out, or
		-- two reminders would keep taking each other's slot on every update.
		if keep then return nil end
		for _, slot in ipairs(slots) do
			if not slot.reminderID and not slot.preview and (not s or slot.order < s.order) then s = slot end
		end
		if not s then return nil end
	end
	if s:IsShown() then HideSlot(s) end

	orderCounter = orderCounter + 1
	s.order, s.label = orderCounter, label
	s.Icon:SetTexture(icon or 134400)
	s.Name:SetText(label)
	if visual == ns.VISUAL_GLOW then
		ns.SetGlow(s.Button, true)
		s.glowFallback = true
	elseif visual ~= nil then
		local f = VisualFrame(s, visual)
		if f then
			f:Show()
			s.visualFrame = f
		else
			ns.SetGlow(s.Button, true)  -- no Blizzard visual alerts: use our own border
			s.glowFallback = true
		end
	end
	s:SetAlpha(1)
	s:Show()
	if not keep then s.Fade:Play() end
	LayoutSlots()
	return s
end

local function FindSlot(id)
	for _, s in ipairs(slots) do
		if s:IsShown() and s.reminderID == id then return s end
	end
end

-- Lasting on-screen alerts: one per reminder that's firing, for as long as it
-- fires. wanted = { [reminderID] = { label, visual, reminder } }; anything not
-- in it is taken down. Called on every pass.
function ns.SyncAlertVisuals(wanted)
	for _, s in ipairs(slots) do
		if s:IsShown() and s.reminderID then
			local w = wanted[s.reminderID]
			if not w or w.visual ~= s.visualType or w.label ~= s.label then HideSlot(s) end
		end
	end
	for id, w in pairs(wanted) do
		if not FindSlot(id) then
			local ok, s = pcall(ShowSlot, w.label, ns.ReminderIcon(w.reminder), w.visual, true)
			if not ok then
				ns.SetError("alert visual", s)
			elseif s then
				s.reminderID, s.visualType = id, w.visual
			end
		end
	end
end

-- Sample icons while HUD Edit Mode is open, so there's something to move and size.
function ns.SetAlertPreview(on)
	GetHolder()
	for _, s in ipairs(slots) do
		if s:IsShown() and s.preview then HideSlot(s) end
	end
	if on then
		for i = 1, PREVIEW_COUNT do
			local r = ns.reminders[i]
			local label = r and r.label or ("Reminder " .. i)
			local s = ShowSlot(label, r and ns.ReminderIcon(r) or 134400, nil, true)
			if s then s.preview = true end
		end
	end
	LayoutSlots()
end

-- For /vigil debug.
function ns.AlertSpotsText()
	local n = #ShownSlots()
	local l = ns.db.alertLayout
	return ("%d shown | %s, %d per row, %s, size %d%%, padding %d, opacity %d%%, names %s, %s"):format(
		n, l.orientation == "V" and "vertical" or "horizontal", l.columns, l.direction:lower(),
		l.size, l.padding, l.opacity, tostring(l.names), (l.x and "moved" or "default place"))
end

-- Plays an alert now: the sound, and the visual for a few seconds (Test button).
function ns.PlayAlert(label, icon, sound, visual)
	ns.lastAlert = ("%s at %s"):format(tostring(label), date("%H:%M:%S"))
	if sound ~= nil then
		local ok, err = pcall(PlaySoundAlert, sound, label)
		if not ok then ns.SetError("alert sound", err) end
	end
	if visual ~= nil then
		local ok, err = pcall(ShowSlot, label, icon, visual)
		if not ok then ns.SetError("alert visual", err) end
	end
end
