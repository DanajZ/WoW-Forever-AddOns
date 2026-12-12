local _, ns = ...

-- Every way into the database: the minimap button, the addon compartment, "Show in WorldGazetteer" in
-- target and focus portrait menus, alt-clicking an item, a creature's best drops in its tooltip,
-- an item's disenchant results in its tooltip, and the options panel.
-- Other addons add their own entries through WorldGazetteer.RegisterMenu / RegisterUnitMenu (API.lua).
local I = {}
ns.Integrations = I

local U, R = ns.UIUtil, ns.Records

local ICON = "Interface\\AddOns\\WorldGazetteer\\Media\\Icon"
local ICON_ROUND = "Interface\\AddOns\\WorldGazetteer\\Media\\IconRound" -- minimap button (masked round)
local TOOLTIP_DROPS = 3          -- drops listed in a creature's tooltip
local TOOLTIP_MIN_CHANCE = 0.02  -- and only those at least this likely

local category

local function Sorted(map)
	local keys = {}
	for k in pairs(map) do keys[#keys + 1] = k end
	table.sort(keys)
	return keys
end

---------------------------------------------------------------------------
-- The menu (minimap button right-click, compartment right-click)
---------------------------------------------------------------------------
function I.OpenOptions()
	if category and Settings and Settings.OpenToCategory then Settings.OpenToCategory(category:GetID()) end
end

local function BuildMenu(_, root)
	root:SetTag("MENU_WORLDGAZETTEER")
	root:CreateTitle("World Gazetteer")
	root:CreateButton("Open the database", function() WorldGazetteer.Toggle() end)
	local npcID = WorldGazetteer.UnitNpcID("target")
	if npcID then
		root:CreateButton("Look up " .. (UnitName("target") or "target"), function() WorldGazetteer.Open("npc", npcID) end)
	end
	if ns.Map.IsShowing() then root:CreateButton("Clear map pins", ns.Map.Clear) end
	root:CreateButton(SETTINGS or "Options", I.OpenOptions)
	for _, owner in ipairs(Sorted(ns.extensions.menus)) do
		local def = ns.extensions.menus[owner]
		root:CreateDivider()
		root:CreateTitle((def.icon and ("|T" .. def.icon .. ":14|t ") or "") .. (def.title or owner))
		for _, entry in ipairs(def.entries or {}) do
			root:CreateButton(entry.text or entry[1], function()
				ns.SafeCall("menu " .. owner, entry.func or entry[2])
			end)
		end
	end
end

function I.OpenMenu(owner)
	MenuUtil.CreateContextMenu(owner, BuildMenu)
end

---------------------------------------------------------------------------
-- Minimap button (the round addon button look: tracking border, dark background)
---------------------------------------------------------------------------
local button

local function PlaceButton()
	local angle = math.rad(ns.db.minimapAngle or 200)
	local radius = (Minimap:GetWidth() / 2) + 5
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function BuildButton()
	button = CreateFrame("Button", "WorldGazetteerMinimapButton", Minimap)
	button:SetSize(31, 31)
	button:SetFrameStrata("MEDIUM")
	button:SetFrameLevel(8)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:RegisterForDrag("LeftButton")
	button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local bg = button:CreateTexture(nil, "BACKGROUND")
	bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	bg:SetSize(24, 24)
	bg:SetPoint("CENTER", button, "TOPLEFT", 15.5, -14.5) -- the ring's circle center
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetTexture(ICON_ROUND)
	icon:SetSize(18, 18)
	icon:SetPoint("CENTER", button, "TOPLEFT", 15.5, -14.5)
	local mask = button:CreateMaskTexture()
	mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(icon)
	icon:AddMaskTexture(mask)
	local border = button:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetSize(53, 53)
	border:SetPoint("TOPLEFT")

	button:SetScript("OnClick", function(self, mouse)
		GameTooltip_Hide()
		if mouse == "RightButton" then I.OpenMenu(self) else WorldGazetteer.Toggle() end
	end)
	button:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local cx, cy = GetCursorPosition()
			local scale = Minimap:GetEffectiveScale()
			ns.db.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
			PlaceButton()
		end)
	end)
	button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip_SetTitle(GameTooltip, "World Gazetteer")
		GameTooltip_AddInstructionLine(GameTooltip, "Click: open the database")
		GameTooltip_AddInstructionLine(GameTooltip, "Right-click: menu.  Drag: move")
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	PlaceButton()
end

function I.UpdateMinimapButton()
	if ns.db.minimapButton then
		if not button then BuildButton() end
		button:Show()
	elseif button then
		button:Hide()
	end
end

---------------------------------------------------------------------------
-- Target and focus portrait menus
---------------------------------------------------------------------------
local function AddUnitMenu(_, root, contextData)
	local unit = contextData and contextData.unit or "target"
	local npcID = WorldGazetteer.UnitNpcID(unit)
	if not npcID then return end
	local extensions = Sorted(ns.extensions.unitMenus)
	if not ns.db.unitMenu and #extensions == 0 then return end
	root:CreateDivider()
	root:CreateTitle("World Gazetteer")
	if ns.db.unitMenu then
		root:CreateButton("Show in World Gazetteer", function() WorldGazetteer.Open("npc", npcID) end)
	end
	for _, owner in ipairs(extensions) do
		ns.SafeCall("unit menu " .. owner, ns.extensions.unitMenus[owner], root, npcID, unit)
	end
end

---------------------------------------------------------------------------
-- Alt-click an item: its page. Blizzard's item buttons (bags, bank, loot, merchant, character
-- sheet, quest rewards, ...) send every modified click through HandleModifiedItemClick, and chat
-- links go through SetItemRef. Both are post-hooked, so Blizzard's own handling runs untouched.
---------------------------------------------------------------------------
local lastAltID, lastAltTime

local function IsAltOnly()
	return IsAltKeyDown() and not IsShiftKeyDown() and not IsControlKeyDown()
end

local function OpenItemFromLink(link)
	if not ns.db.altClickItem or type(link) ~= "string" or not IsAltOnly() then return false end
	local id = tonumber(link:match("item:(%d+)") or "")
	if not id then return false end
	-- one click can pass through both hooks; open once
	local now = GetTime()
	if id == lastAltID and lastAltTime == now then return true end
	lastAltID, lastAltTime = id, now
	ns.Log("alt-click item " .. id)
	WorldGazetteer.Open("item", id)
	return true
end

local function HookAltClick()
	if HandleModifiedItemClick then
		hooksecurefunc("HandleModifiedItemClick", function(link)
			ns.SafeCall("alt-click", OpenItemFromLink, link)
		end)
	else
		ns.Log("HandleModifiedItemClick missing: no alt-click on item buttons")
	end
	if SetItemRef then
		hooksecurefunc("SetItemRef", function(link)
			if ns.SafeCall("alt-click link", OpenItemFromLink, link) and ItemRefTooltip and ItemRefTooltip:IsShown() then
				ItemRefTooltip:Hide() -- the link's own tooltip popped up too; the page replaces it
			end
		end)
	end
end

---------------------------------------------------------------------------
-- Creature tooltips: the best drops
---------------------------------------------------------------------------
local function OnUnitTooltip(tooltip)
	if tooltip ~= GameTooltip or not ns.db.dropTooltip then return end
	local _, unit = tooltip:GetUnit()
	local npcID = unit and WorldGazetteer.UnitNpcID(unit)
	if not npcID then return end
	local parts = {}
	for _, d in ipairs(R.NpcDrops(npcID)) do
		if #parts >= TOOLTIP_DROPS or d.chance < TOOLTIP_MIN_CHANCE then break end
		if d.kind == "kill" and not d.quest then
			parts[#parts + 1] = R.Name("item", d.itemID) .. " " .. U.Pct(d.chance)
		end
	end
	if #parts > 0 then GameTooltip_AddColoredLine(tooltip, "Drops: " .. table.concat(parts, ", "), GRAY_FONT_COLOR, true) end
end

---------------------------------------------------------------------------
-- Item tooltips: what the item disenchants into (bags, bank, loot, chat links, ...)
---------------------------------------------------------------------------
local function OnItemTooltip(tooltip, data)
	if not ns.db.deTooltip or (tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip) then return end
	local itemID = data and data.id
	if not itemID then
		local _, link = tooltip:GetItem()
		itemID = link and tonumber(link:match("item:(%d+)") or "")
	end
	local r = itemID and R.Get("item", itemID)
	if not (r and r.de) then return end
	local de = R.ChancePairs(r.de)
	table.sort(de, function(a, b) return a.chance > b.chance end)
	local parts = {}
	for _, d in ipairs(de) do
		parts[#parts + 1] = U.Pct(d.chance) .. " " .. R.Name("item", d.id)
	end
	if #parts > 0 then GameTooltip_AddColoredLine(tooltip, "Disenchant: " .. table.concat(parts, ", "), GRAY_FONT_COLOR, true) end
end

---------------------------------------------------------------------------
-- Completed quests: redraw the checks after a turn-in or when the option changes
---------------------------------------------------------------------------
function I.RefreshQuestStatus()
	ns.Results.Refresh()
	ns.Pages.RefreshQuestStatus()
end

local questEvents = CreateFrame("Frame")
questEvents:SetScript("OnEvent", function()
	if not ns.db.questStatus then return end
	-- the completed flag can lag the event slightly
	C_Timer.After(1, function() ns.SafeCall("quest status", I.RefreshQuestStatus) end)
end)

---------------------------------------------------------------------------
-- Options panel (Esc > Options > AddOns > WorldGazetteer)
---------------------------------------------------------------------------
local function BuildPanel()
	local panel = CreateFrame("Frame")
	panel.name = "World Gazetteer"
	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("World Gazetteer")
	local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
	sub:SetText("A searchable database of Forever's items, creatures, quests, objects, spells and zones.")

	-- Checkboxes read their saved value here: when created, and each time the panel shows. A
	-- checkbox's own OnShow doesn't fire reliably inside the Settings window on this client.
	local refreshers = {}
	local function RefreshAll()
		for _, f in ipairs(refreshers) do f() end
	end
	panel:SetScript("OnShow", RefreshAll)

	local y = -64
	local function Check(key, text, tip, onChange)
		local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
		cb:SetPoint("TOPLEFT", 20, y)
		local label = cb.Text or cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		if not cb.Text then label:SetPoint("LEFT", cb, "RIGHT", 2, 0) end
		label:SetText(text)
		local function Refresh() cb:SetChecked(ns.db[key] and true or false) end
		refreshers[#refreshers + 1] = Refresh
		cb:SetScript("OnShow", Refresh)
		cb:SetScript("OnClick", function(self)
			ns.db[key] = self:GetChecked() and true or false
			if onChange then ns.SafeCall("option " .. key, onChange) end
		end)
		cb:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip_SetTitle(GameTooltip, text)
			GameTooltip_AddNormalLine(GameTooltip, tip, true)
			GameTooltip:Show()
		end)
		cb:SetScript("OnLeave", GameTooltip_Hide)
		y = y - 30
	end
	Check("minimapButton", "Minimap button", "The round button on the minimap: click opens the database, right-click opens the menu.",
		I.UpdateMinimapButton)
	Check("unitMenu", "Show in World Gazetteer in portrait menus", "Right-click a creature's target or focus portrait to open its page.")
	Check("altClickItem", "Alt-click an item to open it", "Alt-click an item in your bags, the bank, loot, a vendor or a chat link to open its World Gazetteer page.")
	Check("dropTooltip", "Drops in creature tooltips", "Adds a creature's most likely drops to its tooltip.")
	Check("deTooltip", "Disenchant results in item tooltips",
		"Adds what an item disenchants into, with the chance of each result, to its tooltip.")
	Check("questStatus", "Mark completed quests", "Puts a check on quests this character has already turned in, in the results list, on pages and in tooltips.",
		I.RefreshQuestStatus)

	local open = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	open:SetSize(160, 22)
	open:SetPoint("TOPLEFT", 22, y - 10)
	open:SetText("Open the database")
	open:SetScript("OnClick", function()
		if SettingsPanel and SettingsPanel:IsShown() and HideUIPanel then HideUIPanel(SettingsPanel) end
		WorldGazetteer.Toggle()
	end)

	RefreshAll()
	if Settings and Settings.RegisterCanvasLayoutCategory then
		category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
		Settings.RegisterAddOnCategory(category)
	end
end

---------------------------------------------------------------------------
-- Setup (PLAYER_LOGIN, from Core.lua)
---------------------------------------------------------------------------
function ns.OnLogin()
	ns.SafeCall("options panel", BuildPanel)
	ns.SafeCall("minimap button", I.UpdateMinimapButton)
	ns.SafeCall("alt-click hooks", HookAltClick)
	pcall(questEvents.RegisterEvent, questEvents, "QUEST_TURNED_IN")

	local compartment = rawget(_G, "AddonCompartmentFrame")
	if compartment and compartment.RegisterAddon then
		compartment:RegisterAddon({
			text = "World Gazetteer",
			icon = ICON,
			notCheckable = true,
			func = function(_, _, _, _, mouse)
				if mouse == "RightButton" then I.OpenMenu(compartment) else WorldGazetteer.Toggle() end
			end,
		})
	end

	if Menu and Menu.ModifyMenu then
		local function Hook(owner, root, contextData) ns.SafeCall("unit menu", AddUnitMenu, owner, root, contextData) end
		Menu.ModifyMenu("MENU_UNIT_TARGET", Hook)
		Menu.ModifyMenu("MENU_UNIT_FOCUS", Hook)
	else
		ns.Log("Menu.ModifyMenu missing: no portrait menu entry")
	end

	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip)
			ns.SafeCall("tooltip", OnUnitTooltip, tooltip)
		end)
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
			ns.SafeCall("item tooltip", OnItemTooltip, tooltip, data)
		end)
	else
		GameTooltip:HookScript("OnTooltipSetUnit", function(tooltip) ns.SafeCall("tooltip", OnUnitTooltip, tooltip) end)
		local function Hook(tooltip) ns.SafeCall("item tooltip", OnItemTooltip, tooltip) end
		GameTooltip:HookScript("OnTooltipSetItem", Hook)
		if ItemRefTooltip then ItemRefTooltip:HookScript("OnTooltipSetItem", Hook) end
	end
end

-- Menus are built when opened, so a newly registered addon shows up without a rebuild
function ns.OnExtensionsChanged()
	ns.Log("extensions changed")
end
