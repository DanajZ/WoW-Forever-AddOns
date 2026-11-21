local _, ns = ...

-- Health text on the player frame and on nameplates
--
-- Both can show only while the unit is below full health ("only when hurt").
-- Health can be secret to addon code, so it can't be compared to the max;
-- instead the game maps the health fraction through a step curve (full -> 0,
-- anything less -> 1) and the result goes straight into SetAlpha, which
-- accepts secret values. Plain values are just compared.
--
-- Player frame: our own font strings over the player health bar. With both
-- shown, the current value sits at the left end and the percent at the right
-- (the same order as nameplates and the XP strip above it); with one, it's
-- centered ("85%" or "1,234 / 1,450"). Same font (TextStatusBarText) and
-- anchors as Blizzard's HealthBarText/LeftText/RightText, which we fade out
-- while ours show so the two never overlap.
--
-- We don't set Blizzard's showPercentage/showNumeric fields on the bar: those
-- would be addon-tainted, and Blizzard's text code does math on health values
-- that are secret to tainted code. Values come from the bar itself
-- (OnValueChanged / OnMinMaxChanged hooks, so vehicles work too). When a value
-- is secret, the text goes through APIs that accept secrets
-- (BreakUpLargeNumbers, UnitHealthPercent with a curve, SetFormattedText).
--
-- Nameplates: Blizzard's nameplate health bars already show percent and/or
-- value from the "nameplateInfoDisplay" CVar bitfield (Options > Nameplates >
-- Info Display). We just flip those bits, so the text is Blizzard's own. It
-- applies to every nameplate Blizzard shows text on (enemies; friendly plates
-- too if you have them on).

---------------------------------------------------------------------------
-- Player frame module
---------------------------------------------------------------------------
local M = {
	key = "healthText",
	title = "Player health text",
	defaults = {
		percent = false,
		value = false,
		onlyHurt = false, -- only while you're below full health
	},
	HelpLines = {
		"/fui health percent [on | off]  (your health % on the player frame; no on/off toggles)",
		"/fui health value [on | off]  (your health numbers on the player frame)",
		"/fui plates percent [on | off]  (health % on nameplates)",
		"/fui plates value [on | off]  (health numbers on nameplates)",
		"/fui health hurt [on | off]  |  /fui plates hurt [on | off]  (only below full health)",
		"/fui plates name [on | off]  (hide enemy names below full health while health text is on)",
	},
}
ns.HealthText = M

local db
local holder, centerText, leftText, rightText
local hooked = false
local blizzFaded = false
local stats = { updates = 0, secret = false, lastText = "" }

local function Accessible(v)
	if canaccessvalue then return canaccessvalue(v) end
	return true
end

local function HealthBar()
	if PlayerFrame_GetHealthBar then
		local ok, bar = pcall(PlayerFrame_GetHealthBar)
		if ok and bar then return bar end
	end
	local content = PlayerFrame and PlayerFrame.PlayerFrameContent
	local main = content and content.PlayerFrameContentMain
	local container = main and main.HealthBarsContainer
	return container and container.HealthBar
end

-- Blizzard's own text strings live on the bar's container.
local function BlizzardTexts()
	local bar = HealthBar()
	local container = bar and bar:GetParent()
	if not container then return {} end
	return { container.HealthBarText, container.LeftText, container.RightText }
end

local function SetBlizzardFaded(fade)
	if fade == blizzFaded then return end
	for _, fs in pairs(BlizzardTexts()) do
		pcall(fs.SetAlpha, fs, fade and 0 or 1)
	end
	blizzFaded = fade
end

-- 1 while the unit is below full health, 0 at full; the result may be
-- secret. Values are only compared after canaccessvalue says they're plain
-- (even a nil test or `v and ...` on a secret value is blocked).
local hurtCurve
local function HurtAlpha(unit)
	local okV, v = pcall(UnitHealth, unit, false)
	local okM, m = pcall(UnitHealthMax, unit)
	if okV and okM and Accessible(v) and Accessible(m) and v ~= nil and m ~= nil then
		return (v < m) and 1 or 0
	end
	if not hurtCurve then
		if not (C_CurveUtil and C_CurveUtil.CreateCurve and UnitHealthPercent) then return 1 end
		hurtCurve = C_CurveUtil.CreateCurve()
		if Enum and Enum.LuaCurveType then hurtCurve:SetType(Enum.LuaCurveType.Step) end
		hurtCurve:AddPoint(0, 1)
		hurtCurve:AddPoint(0.999, 1)
		hurtCurve:AddPoint(1, 0)
	end
	return UnitHealthPercent(unit, false, hurtCurve)
end
ns.HurtAlpha = HurtAlpha

-- The opposite: 1 at full health, 0 below it (may be secret).
local fullCurve
local function FullAlpha(unit)
	local okV, v = pcall(UnitHealth, unit, false)
	local okM, m = pcall(UnitHealthMax, unit)
	if okV and okM and Accessible(v) and Accessible(m) and v ~= nil and m ~= nil then
		return (v < m) and 0 or 1
	end
	if not fullCurve then
		if not (C_CurveUtil and C_CurveUtil.CreateCurve and UnitHealthPercent) then return 1 end
		fullCurve = C_CurveUtil.CreateCurve()
		if Enum and Enum.LuaCurveType then fullCurve:SetType(Enum.LuaCurveType.Step) end
		fullCurve:AddPoint(0, 0)
		fullCurve:AddPoint(0.999, 0)
		fullCurve:AddPoint(1, 1)
	end
	return UnitHealthPercent(unit, false, fullCurve)
end

local function FormatValue(v)
	return BreakUpLargeNumbers and BreakUpLargeNumbers(v) or tostring(v)
end

-- Sets fs to the bar's health percent. Plain values use Blizzard's rounding
-- (math.ceil); secret ones ask the game for the percent instead.
local function SetPercent(fs, unit, value, maxValue)
	if Accessible(value) and Accessible(maxValue) then
		fs:SetText(math.ceil(value / maxValue * 100) .. "%")
		return
	end
	stats.secret = true
	if UnitHealthPercent and CurveConstants and CurveConstants.ScaleTo100 then
		local pct = UnitHealthPercent(unit, true, CurveConstants.ScaleTo100)
		fs:SetFormattedText("%.0f%%", pct)
	else
		fs:SetText("")
	end
end

local function Update()
	if not holder then return end
	stats.updates = stats.updates + 1
	local active = db.percent or db.value
	SetBlizzardFaded(active)
	local bar = HealthBar()
	if not (active and bar and bar:IsVisible()) then
		holder:Hide()
		return
	end

	local value = bar:GetValue()
	local _, maxValue = bar:GetMinMaxValues()
	local unit = bar.unit or "player"
	if Accessible(maxValue) and (maxValue or 0) <= 0 then
		holder:Hide()
		return
	end
	stats.secret = not (Accessible(value) and Accessible(maxValue))

	centerText:SetText("")
	leftText:SetText("")
	rightText:SetText("")
	if db.percent and db.value then
		leftText:SetText(FormatValue(value))
		SetPercent(rightText, unit, value, maxValue)
	elseif db.percent then
		SetPercent(centerText, unit, value, maxValue)
	else
		centerText:SetFormattedText("%s / %s", FormatValue(value), FormatValue(maxValue))
	end
	if db.onlyHurt then
		holder:SetAlpha(HurtAlpha(unit))
	else
		holder:SetAlpha(1)
	end
	holder:Show()
end

local function SafeUpdate()
	ns.Try("healthText update", Update)
end

local function Build()
	if holder then return true end
	local bar = HealthBar()
	local container = bar and bar:GetParent()
	if not container then return false end

	holder = CreateFrame("Frame", nil, container)
	holder:SetAllPoints(container)
	holder:SetFrameLevel(container:GetFrameLevel() + 3) -- over the heal prediction and absorb bars
	local font = TextStatusBarText and "TextStatusBarText" or "GameFontHighlightSmall"
	centerText = holder:CreateFontString(nil, "OVERLAY", font)
	centerText:SetPoint("CENTER", 0, 0)
	leftText = holder:CreateFontString(nil, "OVERLAY", font)
	leftText:SetPoint("LEFT", 2, 0)
	rightText = holder:CreateFontString(nil, "OVERLAY", font)
	rightText:SetPoint("RIGHT", -2, 0)
	holder:Hide()

	if not hooked then
		bar:HookScript("OnValueChanged", SafeUpdate)
		bar:HookScript("OnMinMaxChanged", SafeUpdate)
		bar:HookScript("OnShow", SafeUpdate)
		bar:HookScript("OnHide", SafeUpdate)
		hooked = true
	end
	return true
end

function M.OnLogin(saved)
	db = saved
	if not Build() then
		ns.SetError("healthText", "player health bar not found")
		return
	end
	local ev = CreateFrame("Frame")
	ev:RegisterEvent("PLAYER_ENTERING_WORLD")
	ev:SetScript("OnEvent", SafeUpdate)
	SafeUpdate()
end

function M.OnSettingChanged(saved)
	db = saved
	SafeUpdate()
end

---------------------------------------------------------------------------
-- Nameplate module (Blizzard's nameplateInfoDisplay CVar)
---------------------------------------------------------------------------
local P = {
	key = "plateHealth",
	title = "Nameplate health text",
	defaults = {
		onlyHurt = true, -- hide the text on plates at full health
		hideName = true, -- hide the name below full health (while health text is on)
	},
	CVAR = "nameplateInfoDisplay",
}
ns.PlateHealth = P

-- Swap mode ("only when hurt" + "hide name", name inside the bar): Blizzard
-- truncates the name to leave room for the health text and bunches the text
-- at the right end, even while one of them is invisible. So we lay our own
-- copies over the bar, each using the full width: the name (shown at full
-- health) and the value at the left / percent at the right (shown below full
-- health). Which one shows is decided by the alpha curves, since the health
-- itself can be secret. Blizzard's name and health text stay underneath at
-- alpha 0. Other layouts (name above the bar, ...) only get the alpha changes.

local pdb
local plateStats = { updates = 0, errors = 0, overlays = 0, swapped = 0 }
local overlays = setmetatable({}, { __mode = "k" }) -- [healthBar] = our strings for that plate
local swappedBars = {} -- [healthBar] = true while our overlay replaces Blizzard's text

local function PlateParts(unit)
	if not (C_NamePlate and C_NamePlate.GetNamePlateForUnit) then return nil end
	local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
	local uf = ok and plate and plate.UnitFrame
	local container = uf and uf.HealthBarsContainer
	local bar = container and container.healthBar
	if not (uf and bar) then return nil end
	return bar, container, uf["name"]
end

local function HealthTextOn()
	return P.Get("percent") or P.Get("value")
end

-- Records a failed alpha lookup and returns the fallback (1 = shown).
local function SafeAlpha(fn, unit, where)
	local ok, v = pcall(fn, unit)
	if ok then return v end
	plateStats.errors = plateStats.errors + 1
	ns.SetError(where, v)
	return 1
end

local function SetAlphas(alpha, ...)
	for i = 1, select("#", ...) do
		local fs = select(i, ...)
		if fs then pcall(fs.SetAlpha, fs, alpha) end
	end
end

-- Whether Blizzard puts the name inside the health bar. Read from the setup
-- options Blizzard lays the plates out with (Modern and Block styles), since
-- asking a restricted nameplate region for its anchors doesn't work.
local function NameInsideBar(name, container)
	local opts = NamePlateSetupOptions
	local styles = NamePlateConstants and NamePlateConstants.NAME_ANCHOR_STYLES
	if opts and styles and opts.unitNameAnchorStyle ~= nil then
		return opts.unitNameAnchorStyle == styles.InsideHealthBar
	end
	local ok, point, rel = pcall(name.GetPoint, name, 1)
	return ok and point == "LEFT" and rel == container
end

-- Copies font, shadow and color from one of Blizzard's plate strings.
local function CopyFont(dst, src)
	local okObj, obj = pcall(src.GetFontObject, src)
	if okObj and obj then dst:SetFontObject(obj) end
	local okC, r, g, b = pcall(src.GetTextColor, src)
	if okC then pcall(dst.SetTextColor, dst, r, g, b) end
	local okS, sx, sy = pcall(src.GetShadowOffset, src)
	if okS then pcall(dst.SetShadowOffset, dst, sx, sy) end
	local ok, file, size, flags = pcall(src.GetFont, src)
	if ok and file then
		dst:SetFont(file, size, flags)
	elseif SystemFont_NamePlate then
		dst:SetFontObject(SystemFont_NamePlate)
	end
end

local function GetOverlay(bar, container)
	local o = overlays[bar]
	if o then return o end
	local f = CreateFrame("Frame", nil, bar)
	f:SetAllPoints(container)
	o = { frame = f }
	o.name = f:CreateFontString(nil, "OVERLAY")
	o.name:SetPoint("LEFT", container, "LEFT", 4, 0)
	o.name:SetPoint("RIGHT", container, "RIGHT", -4, 0)
	o.name:SetJustifyH("LEFT")
	o.name:SetWordWrap(false)
	o.left = f:CreateFontString(nil, "OVERLAY")
	o.left:SetPoint("LEFT", bar, "LEFT", 4, 0)
	o.right = f:CreateFontString(nil, "OVERLAY")
	o.right:SetPoint("RIGHT", bar, "RIGHT", -4, 0)
	o.center = f:CreateFontString(nil, "OVERLAY")
	o.center:SetPoint("CENTER", bar, "CENTER", 0, 0)
	overlays[bar] = o
	plateStats.overlays = plateStats.overlays + 1
	return o
end

local function PlateValueText(unit)
	local v = UnitHealth(unit)
	if AbbreviateLargeNumbers then return AbbreviateLargeNumbers(v) end -- what Blizzard's plates use
	return BreakUpLargeNumbers and BreakUpLargeNumbers(v) or tostring(v)
end

local function SetPlatePercent(fs, unit)
	local okV, v = pcall(UnitHealth, unit)
	local okM, m = pcall(UnitHealthMax, unit)
	if okV and okM and Accessible(v) and Accessible(m) and m > 0 then
		fs:SetText(math.ceil(v / m * 100) .. "%")
	elseif UnitHealthPercent and CurveConstants and CurveConstants.ScaleTo100 then
		fs:SetFormattedText("%.0f%%", UnitHealthPercent(unit, true, CurveConstants.ScaleTo100))
	else
		fs:SetText("")
	end
end

local function Unswap(bar, name)
	local o = overlays[bar]
	if o then o.frame:Hide() end
	if swappedBars[bar] then
		swappedBars[bar] = nil
		SetAlphas(1, name)
	end
end

-- Draws our full-width name and health text over the bar.
local function SwapPlate(unit, bar, container, name)
	local o = GetOverlay(bar, container)
	local showPct, showVal = bar.showPercentage == true, bar.showNumeric == true

	-- Name text and color may be secret: pass them through without testing them.
	CopyFont(o.name, name)
	local okT, text = pcall(name.GetText, name)
	if not (okT and pcall(o.name.SetText, o.name, text)) then
		pcall(o.name.SetText, o.name, UnitName(unit))
	end

	for _, fs in ipairs({ o.left, o.right, o.center }) do
		CopyFont(fs, bar.LeftText or name)
		fs:SetText("")
	end
	if showPct and showVal then
		o.left:SetText(PlateValueText(unit))
		SetPlatePercent(o.right, unit)
	elseif showPct then
		SetPlatePercent(o.center, unit)
	elseif showVal then
		o.center:SetText(PlateValueText(unit))
	end

	local hurt = SafeAlpha(HurtAlpha, unit, "plateHealth alpha")
	local full = SafeAlpha(FullAlpha, unit, "plateHealth name")
	o.left:SetAlpha(hurt)
	o.right:SetAlpha(hurt)
	o.center:SetAlpha(hurt)
	o.name:SetAlpha(full)
	o.frame:Show()

	SetAlphas(0, bar.Text, bar.LeftText, bar.RightText, name)
	swappedBars[bar] = true
end

-- Sets up one unit's nameplate text for the current options.
local function UpdatePlate(unit)
	local bar, container, name = PlateParts(unit)
	if not bar then return end
	plateStats.updates = plateStats.updates + 1

	local textShown = bar.showPercentage == true or bar.showNumeric == true -- Blizzard's per-plate decision
	local nameShown = name and select(2, pcall(name.IsShown, name)) == true
	if pdb and pdb.onlyHurt and pdb.hideName and textShown and nameShown and NameInsideBar(name, container) then
		SwapPlate(unit, bar, container, name)
		return
	end

	-- Any other layout: just fade Blizzard's own strings.
	Unswap(bar, name)
	local alpha = (pdb and pdb.onlyHurt) and SafeAlpha(HurtAlpha, unit, "plateHealth alpha") or 1
	SetAlphas(alpha, bar.Text, bar.LeftText, bar.RightText)
	if name then
		local nameAlpha = 1
		if pdb and pdb.hideName and HealthTextOn() then
			nameAlpha = SafeAlpha(FullAlpha, unit, "plateHealth name")
		end
		SetAlphas(nameAlpha, name)
	end
end

local function UpdateAllPlates()
	if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
	for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
		local unit = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
		if unit then UpdatePlate(unit) end
	end
end

local function OnPlateEvent(_, event, unit)
	if event == "NAME_PLATE_UNIT_REMOVED" then
		-- Plates are reused; put Blizzard's text back for whoever gets this one.
		local bar, _, name = PlateParts(unit)
		if bar then
			Unswap(bar, name)
			SetAlphas(1, bar.Text, bar.LeftText, bar.RightText, name)
		end
		return
	end
	if not (pdb and (pdb.onlyHurt or pdb.hideName)) then return end
	if event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_TARGET_CHANGED" then
		-- Target changes can show/hide text on simplified plates; let Blizzard update first.
		C_Timer.After(0, function() ns.Try("plateHealth update", UpdateAllPlates) end)
	elseif event == "NAME_PLATE_UNIT_ADDED" then
		UpdatePlate(unit)
		-- Blizzard may set the plate's name and text after us; check again next frame.
		C_Timer.After(0, function() ns.Try("plateHealth update", UpdatePlate, unit) end)
	elseif unit then
		UpdatePlate(unit)
	end
end

function P.OnLogin(saved)
	pdb = saved
	local ev = CreateFrame("Frame")
	for _, e in ipairs({ "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "UNIT_HEALTH", "UNIT_MAXHEALTH",
		"UNIT_NAME_UPDATE", "UNIT_FACTION", "PLAYER_TARGET_CHANGED", "PLAYER_ENTERING_WORLD" }) do
		pcall(ev.RegisterEvent, ev, e)
	end
	ev:SetScript("OnEvent", function(...) ns.Try("plateHealth event", OnPlateEvent, ...) end)
	ns.Try("plateHealth update", UpdateAllPlates)
end

function P.OnSettingChanged(saved)
	pdb = saved
	ns.Try("plateHealth update", UpdateAllPlates)
end

local pendingPlate = {} -- [index] = value, waiting for combat to end
local plateErr

local function PlateBit(kind)
	local e = Enum and Enum.NamePlateInfoDisplay
	if not e then return nil end
	return kind == "percent" and e.CurrentHealthPercent or e.CurrentHealthValue
end

function P.Available()
	return C_CVar and C_CVar.GetCVar and C_CVar.SetCVarBitfield and C_CVar.GetCVar(P.CVAR) ~= nil
		and PlateBit("percent") ~= nil
end

function P.Get(kind)
	if not P.Available() then return false end
	local idx = PlateBit(kind)
	if pendingPlate[idx] ~= nil then return pendingPlate[idx] end
	local ok, v = pcall(C_CVar.GetCVarBitfield, P.CVAR, idx)
	return ok and v and true or false
end

local regenFrame
local function ApplyPending()
	for idx, v in pairs(pendingPlate) do
		local ok, err = pcall(C_CVar.SetCVarBitfield, P.CVAR, idx, v)
		if not ok then
			plateErr = tostring(err)
			ns.SetError("plateHealth", err)
		end
	end
	wipe(pendingPlate)
	ns.Try("plateHealth update", UpdateAllPlates) -- names depend on whether health text is on
	if ns.RefreshOptions then ns.RefreshOptions() end
end

-- Returns true if applied now, false if it waits for combat to end.
function P.Set(kind, value)
	if not P.Available() then
		ns.Msg("nameplate health text isn't available on this client.")
		return false
	end
	pendingPlate[PlateBit(kind)] = value and true or false
	if InCombatLockdown() then
		if not regenFrame then
			regenFrame = CreateFrame("Frame")
			regenFrame:SetScript("OnEvent", function(self)
				self:UnregisterEvent("PLAYER_REGEN_ENABLED")
				ApplyPending()
			end)
		end
		regenFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
		return false
	end
	ApplyPending()
	return true
end

---------------------------------------------------------------------------
-- Slash and debug
---------------------------------------------------------------------------
local function ParseSwitch(rest, current)
	if rest == "on" then return true end
	if rest == "off" then return false end
	if rest == "" or rest == "toggle" then return not current end
	return nil
end

local LABEL = { percent = "health percent", value = "health numbers" }

function M.Slash(saved, msg)
	local target, kind, rest = msg:match("^(%a+)%s+(%a+)%s*(%S*)$")
	if not target then target = msg:match("^(%a+)$") end
	if target ~= "health" and target ~= "plates" then return false end
	local known = kind == "percent" or kind == "value" or kind == "hurt" or (kind == "name" and target == "plates")
	if not known then
		for _, line in ipairs(M.HelpLines) do ns.Msg(line) end
		return true
	end

	if kind == "name" then
		local pt = ns.db[P.key]
		local v = ParseSwitch(rest, pt.hideName)
		if v == nil then
			for _, line in ipairs(M.HelpLines) do ns.Msg(line) end
			return true
		end
		pt.hideName = v
		ns.SettingChanged(P)
		ns.Msg("nameplate names " .. (v and "hidden below full health." or "always shown."))
	elseif kind == "hurt" then
		local mod = target == "health" and M or P
		local t = ns.db[mod.key]
		local v = ParseSwitch(rest, t.onlyHurt)
		if v == nil then
			for _, line in ipairs(M.HelpLines) do ns.Msg(line) end
			return true
		end
		t.onlyHurt = v
		ns.SettingChanged(mod)
		ns.Msg(("%s health text: %s."):format(target == "health" and "player frame" or "nameplate",
			v and "only below full health" or "always"))
	elseif target == "health" then
		db = saved
		local v = ParseSwitch(rest, db[kind])
		if v == nil then
			for _, line in ipairs(M.HelpLines) do ns.Msg(line) end
			return true
		end
		db[kind] = v
		ns.SettingChanged(M)
		ns.Msg(("player frame %s %s."):format(LABEL[kind], v and "on" or "off"))
	else
		local v = ParseSwitch(rest, P.Get(kind))
		if v == nil then
			for _, line in ipairs(M.HelpLines) do ns.Msg(line) end
			return true
		end
		local now = P.Set(kind, v)
		ns.Msg(("nameplate %s %s%s"):format(LABEL[kind], v and "on" or "off",
			now and "." or " after combat."))
	end
	if ns.RefreshOptions then ns.RefreshOptions() end
	return true
end

function M.Debug(saved)
	local bar = HealthBar()
	ns.Msg(("onlyHurt=%s alpha=%s"):format(tostring(saved.onlyHurt),
		holder and (Accessible(holder:GetAlpha()) and ("%.2f"):format(holder:GetAlpha()) or "secret") or "-"))
	ns.Msg(("percent=%s value=%s built=%s hooked=%s shown=%s blizzFaded=%s updates=%d secret=%s"):format(
		tostring(saved.percent), tostring(saved.value), tostring(holder ~= nil), tostring(hooked),
		tostring(holder and holder:IsShown() or false), tostring(blizzFaded), stats.updates, tostring(stats.secret)))
	if bar then
		ns.Msg(("bar unit=%s visible=%s canaccessvalue=%s UnitHealthPercent=%s"):format(tostring(bar.unit),
			tostring(bar:IsVisible()), tostring(canaccessvalue ~= nil), tostring(UnitHealthPercent ~= nil)))
	else
		ns.Msg("player health bar not found")
	end
end

function P.Debug(saved)
	local swapped = 0
	for _ in pairs(swappedBars) do swapped = swapped + 1 end
	ns.Msg(("onlyHurt=%s hideName=%s hurtCurve=%s fullCurve=%s"):format(tostring(saved.onlyHurt),
		tostring(saved.hideName), tostring(hurtCurve ~= nil), tostring(fullCurve ~= nil)))
	ns.Msg(("plateUpdates=%d alphaErrors=%d overlays=%d swappedNow=%d"):format(plateStats.updates,
		plateStats.errors, plateStats.overlays, swapped))
	-- Your target's plate, if any: which layout it got and why.
	local bar, container, name = PlateParts("target")
	if bar and name then
		local okShown, shown = pcall(name.IsShown, name)
		ns.Msg(("target plate: showPct=%s showNum=%s nameShown=%s nameInside=%s swapped=%s"):format(
			tostring(bar.showPercentage), tostring(bar.showNumeric), tostring(okShown and shown),
			tostring(NameInsideBar(name, container)), tostring(swappedBars[bar] == true)))
	end
	if not P.Available() then
		ns.Msg("not available (CVar " .. P.CVAR .. " or Enum.NamePlateInfoDisplay missing)")
		return
	end
	local pending = {}
	for idx, v in pairs(pendingPlate) do pending[#pending + 1] = idx .. "=" .. tostring(v) end
	ns.Msg(("%s=%q percent=%s value=%s pending=%s lastErr=%s"):format(P.CVAR, tostring(C_CVar.GetCVar(P.CVAR)),
		tostring(P.Get("percent")), tostring(P.Get("value")),
		#pending > 0 and table.concat(pending, ",") or "none", tostring(plateErr or "none")))
end

ns.RegisterModule(M)
ns.RegisterModule(P)
