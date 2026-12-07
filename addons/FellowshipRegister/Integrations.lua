local _, ns = ...

---------------------------------------------------------------------------
-- Player tooltips
---------------------------------------------------------------------------
-- With "Show on tooltips" on, a recorded player's tooltip says whether they're
-- flagged (and why), how often you grouped, and your note. Matched by GUID.
local function OnUnitTooltip(tooltip, data)
	if not ns.db.tooltip or tooltip ~= GameTooltip then return end
	local guid = data and data.guid
	if not ns.IsPlayerGUID(guid) then return end
	local p = ns.db.players[guid]
	-- a player you added by name gets their ID the first time you mouse over them
	if not p and ns.HasPending() and ns.LinkPending(guid, ns.InfoFromGUID(guid)) then p = ns.db.players[guid] end
	if not p then return end
	if p.flag then
		local reason = p.flag.reason ~= "" and p.flag.reason or "no reason given"
		GameTooltip_AddErrorLine(tooltip, "Fellowship Register: flagged (" .. reason .. ")", true)
	end
	if (p.groups or 0) > 0 then
		GameTooltip_AddDisabledLine(tooltip, "Grouped with you " .. (p.groups == 1 and "once" or (p.groups .. " times")))
	end
	if p.note and p.note:find("%S") then
		GameTooltip_AddNormalLine(tooltip, "Note: " .. p.note, true)
	end
end

---------------------------------------------------------------------------
-- Player right-click menus
---------------------------------------------------------------------------
-- Unit menus Blizzard tags "MENU_UNIT_<which>" (UnitPopupShared.lua). FRIEND is
-- also the menu for right-clicking a player's name in chat (FriendsFrame_ShowDropdown).
local MENUS = { "PARTY", "PLAYER", "RAID_PLAYER", "RAID", "TARGET", "FOCUS", "FRIEND", "CHAT_ROSTER", "RECENT_ALLY" }

local function MenuGUID(contextData)
	if not contextData then return nil end
	local guid = contextData.guid
	if not ns.IsPlayerGUID(guid) and contextData.unit then guid = UnitGUID(contextData.unit) end
	-- Right-clicking a name in chat: the chat line knows its sender's GUID.
	if not ns.IsPlayerGUID(guid) and contextData.lineID and C_ChatInfo and C_ChatInfo.GetChatLineSenderGUID then
		local ok, lineGuid = pcall(C_ChatInfo.GetChatLineSenderGUID, contextData.lineID)
		if ok then guid = lineGuid end
	end
	if ns.IsPlayerGUID(guid) then return guid end
	-- Otherwise only a name is known; use it for players already recorded.
	local name = contextData.name
	if ns.Readable(name) and type(name) == "string" then
		local server = contextData.server
		if ns.Readable(server) and type(server) == "string" and server ~= "" then name = name .. "-" .. server end
		return ns.FindByName(name)
	end
end

local function EnsureRecord(guid, contextData)
	local info
	if contextData.unit then
		local unitGuid
		unitGuid, info = ns.ReadUnit(contextData.unit)
		if unitGuid ~= guid then info = nil end
	end
	info = info or ns.InfoFromGUID(guid)
	if not (ns.db.players[guid] or info) then return false end
	if info then ns.UpdateRecord(guid, info) end
	return true
end

local function ModifyMenu(owner, root, contextData)
	if not ns.db.menu then return end
	local guid = MenuGUID(contextData)
	if not guid or guid == UnitGUID("player") then return end
	if not ns.db.players[guid] and ns.IsPlayerGUID(guid) and ns.HasPending() then
		local _, unitInfo
		if contextData.unit then _, unitInfo = ns.ReadUnit(contextData.unit) end
		ns.LinkPending(guid, unitInfo or ns.InfoFromGUID(guid))
	end
	local p = ns.db.players[guid]
	root:CreateDivider()
	root:CreateTitle("Fellowship Register")
	if p and p.flag then
		root:CreateButton("Show flag", function() if ns.ShowPlayer then ns.ShowPlayer(guid) end end)
		root:CreateButton("Remove flag", function() ns.SetFlag(guid, false) end)
	else
		root:CreateButton("Flag player", function()
			if not EnsureRecord(guid, contextData) then
				ns.Msg("can't read that player's details right now. Target them and type /fellows flag.")
				return
			end
			ns.SetFlag(guid, true)
			if ns.ShowPlayer then ns.ShowPlayer(guid) end
		end)
		if p then
			root:CreateButton("Show in Fellowship Register", function() if ns.ShowPlayer then ns.ShowPlayer(guid) end end)
		end
	end
end

---------------------------------------------------------------------------
-- Minimap button (same look as WorldGazetteer's: tracking border, dark background)
---------------------------------------------------------------------------
local ICON = ns.ICON
local button

local function PlaceButton()
	local angle = math.rad(ns.db.minimapAngle or 160)
	local radius = (Minimap:GetWidth() / 2) + 5
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function OpenButtonMenu(owner)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle("Fellowship Register")
		root:CreateCheckbox("Record everyone I group with", function() return ns.db.history end,
			function() SlashCmdList.FELLOWSHIPREGISTER("history") end)
		root:CreateCheckbox("Warn me about flagged players", function() return ns.db.alerts end,
			function() SlashCmdList.FELLOWSHIPREGISTER("alerts") end)
		root:CreateButton("Flag my target", function() SlashCmdList.FELLOWSHIPREGISTER("flag") end)
		root:CreateDivider()
		root:CreateButton("Settings and message templates", function() if ns.OpenOptions then ns.OpenOptions() end end)
		root:CreateButton("Hide minimap button", function() SlashCmdList.FELLOWSHIPREGISTER("minimap off") end)
	end)
end

local function ShowButtonTooltip(self)
	GameTooltip:SetOwner(self, "ANCHOR_LEFT")
	GameTooltip_SetTitle(GameTooltip, "Fellowship Register")
	local flagged = 0
	for guid in pairs(ns.present) do
		local p = ns.db.players[guid]
		if p and p.flag then flagged = flagged + 1 end
	end
	if flagged > 0 then
		GameTooltip_AddErrorLine(GameTooltip, flagged .. (flagged == 1 and " flagged player" or " flagged players") .. " in your group")
	end
	if not ns.db.alerts then GameTooltip_AddDisabledLine(GameTooltip, "Warnings are off") end
	GameTooltip_AddInstructionLine(GameTooltip, "Click: open the list")
	GameTooltip_AddInstructionLine(GameTooltip, "Right-click: menu.  Drag: move")
	GameTooltip:Show()
end

local function BuildButton()
	button = CreateFrame("Button", "FellowshipRegisterMinimapButton", Minimap)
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
	icon:SetTexture(ICON)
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
		if mouse == "RightButton" then
			OpenButtonMenu(self)
		elseif ns.ToggleWindow then
			ns.ToggleWindow()
		end
	end)
	button:SetScript("OnDragStart", function(self)
		GameTooltip_Hide()
		self:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local cx, cy = GetCursorPosition()
			local scale = Minimap:GetEffectiveScale()
			ns.db.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
			PlaceButton()
		end)
	end)
	button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	button:SetScript("OnEnter", function(self) ns.SafeCall("minimap tooltip", ShowButtonTooltip, self) end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	PlaceButton()
end

function ns.UpdateMinimapButton()
	if ns.db.minimapButton then
		if not button then BuildButton() end
		button:Show()
	elseif button then
		button:Hide()
	end
end

function ns.InitIntegrations()
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType
		and Enum.TooltipDataType.Unit then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip, data)
			ns.SafeCall("tooltip", OnUnitTooltip, tooltip, data)
		end)
		ns.tooltipHooked = true
	end
	if Menu and Menu.ModifyMenu then
		for _, which in ipairs(MENUS) do
			Menu.ModifyMenu("MENU_UNIT_" .. which, function(owner, root, contextData)
				ns.SafeCall("menu", ModifyMenu, owner, root, contextData)
			end)
		end
		ns.menuHooked = true
	end
	ns.SafeCall("minimap button", ns.UpdateMinimapButton)
end
