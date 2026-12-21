--[[ XNMM ]]--

-- One minimap button that holds all the others. XNMM finds the minimap buttons that addons make,
-- takes them off the minimap and shows them in a small dropdown that opens when you click the XNMM
-- button. Blizzard's own minimap buttons (tracking, mail, clock, zoom...) stay where they are.

local DEFAULTS = {
	angle = 210, -- where the XNMM button sits around the minimap, in degrees
	cols = 5, -- buttons per row in the dropdown
	locked = false, -- the XNMM button can't be dragged
	stay = false, -- keep the dropdown open until you click XNMM again
	ignore = {}, -- [frame name] = true: leave this button on the minimap
	add = {}, -- [frame name] = true: collect this frame even if it doesn't look like a minimap button
}

local CELL, GAP, PAD = 32, 4, 8 -- dropdown grid
local CLOSE_DELAY = 1.5 -- seconds the mouse can be away before the dropdown closes

local db
local mainButton, panel, emptyText
local collected = {} -- [button] = what XNMM changed, to put it back
local order = {} -- collected buttons, in the order they were found

local function Print(message)
	DEFAULT_CHAT_FRAME:AddMessage("|cff8f6fffXNMM|r " .. message)
end

-- Blizzard's own frames around the minimap, in case one of them ever looks like an addon's
local BLIZZARD = {
	MinimapZoomIn = true, MinimapZoomOut = true, MiniMapTracking = true, MiniMapTrackingButton = true,
	MiniMapTrackingFrame = true, GameTimeFrame = true, MiniMapMailFrame = true, MinimapBackdrop = true,
	MiniMapWorldMapButton = true, MinimapZoneTextButton = true, MiniMapBattlefieldFrame = true,
	MiniMapLFGFrame = true, QueueStatusMinimapButton = true, QueueStatusButton = true,
	TimeManagerClockButton = true, AddonCompartmentFrame = true, ExpansionLandingPageMinimapButton = true,
	MiniMapInstanceDifficulty = true, GuildInstanceDifficulty = true, MiniMapChallengeMode = true,
	MinimapToggleButton = true, MiniMapMeetingStoneFrame = true, MiniMapVoiceChatFrame = true,
	MinimapCompassTexture = true, MinimapNorthTag = true, HybridMinimap = true, MinimapCluster = true,
	MiniMapRecordingButton = true, FeedbackUIButton = true, Minimap = true,
}

local function Meta(frame, method)
	return getmetatable(frame).__index[method]
end

-- true when frame is frame2 or one of the frames frame2 sits in
local function IsAncestor(frame, frame2)
	while frame2 do
		if frame2 == frame then return true end
		frame2 = frame2:GetParent()
	end
	return false
end

-- why a frame can never be collected, even when you ask for it
local function Refuse(frame, name)
	if type(frame) ~= "table" or type(frame.GetFrameStrata) ~= "function" or type(frame.GetScript) ~= "function" then
		return "not a frame"
	end
	if frame:IsForbidden() then return "forbidden" end
	if frame == mainButton or frame == panel then return "XNMM itself" end
	if IsAncestor(frame, panel) or IsAncestor(frame, mainButton) then return "holds the minimap" end
	if not name then return "no name" end
	if BLIZZARD[name] then return "Blizzard" end
	-- a global made by Blizzard's code is secure, one made by an addon is not
	if type(issecurevariable) == "function" and issecurevariable(name) then return "Blizzard" end
	if frame:IsProtected() then return "protected" end
	return nil
end

-- why a frame is not collected, or nil when it is a minimap button
local function WhyNot(frame)
	local name = type(frame) == "table" and type(frame.GetName) == "function" and frame:GetName() or nil
	local refused = Refuse(frame, name)
	if refused then return refused end
	if db.ignore[name] then return "on your ignore list" end
	if db.add[name] then return nil end
	if name:find("^LibDBIcon10_") then return nil end
	local clickable = (frame:IsObjectType("Button") and frame:GetScript("OnClick"))
		or frame:GetScript("OnMouseUp") or frame:GetScript("OnMouseDown")
	if not clickable then return "not clickable" end
	local w, h = frame:GetSize()
	if w < 14 or h < 14 or w > 50 or h > 50 then return "wrong size" end
	-- map pins (quest objectives, herbs, notes) are numbered or called pins
	if name:find("%d$") or name:find("Pin%d") or name:find("[Pp]in$") then return "looks like a map pin" end
	return nil
end

-- every named frame on or around the minimap
local function Candidates()
	local list, seen = {}, {}
	local function From(parent)
		if not parent then return end
		for _, child in ipairs({parent:GetChildren()}) do
			if not seen[child] then
				seen[child] = true
				table.insert(list, child)
			end
		end
	end
	From(Minimap)
	From(MinimapBackdrop)
	From(MinimapCluster)
	for name in pairs(db.add) do
		local frame = _G[name]
		if type(frame) == "table" and type(frame.GetObjectType) == "function" and not seen[frame] then
			seen[frame] = true
			table.insert(list, frame)
		end
	end
	return list
end

local Layout

-- OnShow / OnHide of the buttons (and of the dropdown itself, which shows and hides all of them):
-- one layout on the next frame instead of one per button
local layoutQueued = false
local function QueueLayout()
	if layoutQueued then return end
	layoutQueued = true
	C_Timer.After(0, function()
		layoutQueued = false
		Layout()
	end)
end

-- strata and level, also on buttons that locked theirs (the common minimap button library does): unlock, set, lock again as asked
local function SetLayer(button, strata, level, fixedStrata, fixedLevel)
	if button.SetFixedFrameStrata then Meta(button, "SetFixedFrameStrata")(button, false) end
	if button.SetFixedFrameLevel then Meta(button, "SetFixedFrameLevel")(button, false) end
	Meta(button, "SetFrameStrata")(button, strata)
	Meta(button, "SetFrameLevel")(button, level)
	if button.SetFixedFrameStrata then Meta(button, "SetFixedFrameStrata")(button, fixedStrata and true or false) end
	if button.SetFixedFrameLevel then Meta(button, "SetFixedFrameLevel")(button, fixedLevel and true or false) end
end

local hooked = {} -- [button] = true once its OnShow / OnHide are hooked (hooks can't be removed)
local OVERRIDES = {"SetPoint", "ClearAllPoints", "SetParent", "SetFrameStrata", "SetFrameLevel", "SetAlpha"}
local FADE_METHODS = {"Play", "Restart"}

-- animations that fade the whole button out and leave it invisible: buttons set to show only when the mouse is
-- over the minimap use one (the common minimap button library keeps it in button.fadeOut). Looping ones (a flash,
-- a pulse) are left alone.
local function FadeGroups(button)
	local list, seen = {}, {}
	local function Add(group)
		if type(group) == "table" and not seen[group] and type(group.Play) == "function" and type(group.Stop) == "function" then
			seen[group] = true
			table.insert(list, group)
		end
	end
	Add(rawget(button, "fadeOut"))
	if type(button.GetAnimationGroups) ~= "function" then return list end
	for _, group in ipairs({button:GetAnimationGroups()}) do
		local looping = group.GetLooping and group:GetLooping()
		if (not looping or looping == "NONE") and group.GetAnimations then
			for _, anim in ipairs({group:GetAnimations()}) do
				local target = anim.GetTarget and anim:GetTarget() or button
				if anim:IsObjectType("Alpha") and target == button and anim.GetToAlpha and anim:GetToAlpha() <= 0.05 then
					Add(group)
					break
				end
			end
		end
	end
	return list
end

-- inside the dropdown a button stays fully visible: its fade-out is stopped and can't be played until it's let go
local function HoldVisible(button, info)
	local ok, groups = pcall(FadeGroups, button)
	for _, group in ipairs(ok and groups or {}) do
		local own = {}
		for _, method in ipairs(FADE_METHODS) do
			own[method] = rawget(group, method)
			group[method] = function() end
		end
		info.fades[group] = own
		pcall(group.Stop, group)
	end
	Meta(button, "SetAlpha")(button, 1)
end

local function Grab(button)
	if collected[button] then return end
	local info = {parent = button:GetParent(), points = {}, onDragStart = button:GetScript("OnDragStart"),
		strata = button:GetFrameStrata(), level = button:GetFrameLevel(), own = {}, alpha = button:GetAlpha(), fades = {},
		fixedStrata = button.IsFixedFrameStrata and button:IsFixedFrameStrata(),
		fixedLevel = button.IsFixedFrameLevel and button:IsFixedFrameLevel()}
	for i = 1, button:GetNumPoints() do
		info.points[i] = {button:GetPoint(i)}
	end
	local ok = pcall(Meta(button, "SetParent"), button, panel)
	if not ok or button:GetParent() ~= panel then return end
	collected[button] = info
	table.insert(order, button)
	-- addons move their buttons back around the minimap (on login, on drag, on settings changes):
	-- inside the dropdown those calls only remember where the addon wanted it, for when it's let go
	for _, method in ipairs(OVERRIDES) do
		info.own[method] = rawget(button, method)
	end
	button.SetPoint = function(_, ...)
		if info.cleared then info.points, info.cleared = {}, false end
		table.insert(info.points, {...})
	end
	button.ClearAllPoints = function() info.cleared = true end
	button.SetParent = function(_, parent) info.parent = parent end
	button.SetFrameStrata = function(_, strata) info.strata = strata end
	button.SetFrameLevel = function(_, level) info.level = level end
	-- buttons shown only on mouseover fade to nothing; in the dropdown they stay visible
	button.SetAlpha = function(_, alpha) info.alpha = alpha end
	HoldVisible(button, info)
	button:SetScript("OnDragStart", nil)
	if not hooked[button] then
		button:HookScript("OnShow", function() if collected[button] then QueueLayout() end end)
		button:HookScript("OnHide", function() if collected[button] then QueueLayout() end end)
		hooked[button] = true
	end
end

local function Release(button)
	local info = collected[button]
	if not info then return end
	collected[button] = nil
	for i, b in ipairs(order) do
		if b == button then table.remove(order, i) break end
	end
	for _, method in ipairs(OVERRIDES) do
		button[method] = info.own[method]
	end
	for group, own in pairs(info.fades) do
		for _, method in ipairs(FADE_METHODS) do
			group[method] = own[method]
		end
	end
	-- back to the alpha its addon last asked for; a show-only-on-mouseover button starts hidden again
	local alpha = tonumber(info.alpha) or 1
	if rawget(button, "showOnMouseOver") == true then alpha = 0 end
	Meta(button, "SetAlpha")(button, alpha)
	Meta(button, "SetParent")(button, info.parent or Minimap)
	SetLayer(button, info.strata, info.level, info.fixedStrata, info.fixedLevel)
	Meta(button, "ClearAllPoints")(button)
	local placed = false
	for _, point in ipairs(info.points) do
		placed = pcall(Meta(button, "SetPoint"), button, unpack(point)) or placed
	end
	if not placed then Meta(button, "SetPoint")(button, "CENTER", Minimap, "CENTER") end
	button:SetScript("OnDragStart", info.onDragStart)
end

function Layout()
	if not panel then return end
	local shown = {}
	for _, button in ipairs(order) do
		if button:IsShown() then table.insert(shown, button) end
	end
	local cols = math.max(1, math.min(db.cols, #shown))
	local rows = math.max(1, math.ceil(#shown / cols))
	local strata, level = panel:GetFrameStrata(), panel:GetFrameLevel() + 2
	for i, button in ipairs(shown) do
		local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
		local scale = button:GetScale()
		if scale <= 0 then scale = 1 end
		Meta(button, "ClearAllPoints")(button)
		Meta(button, "SetPoint")(button, "CENTER", panel, "TOPLEFT",
			(PAD + CELL / 2 + col * (CELL + GAP)) / scale, -(PAD + CELL / 2 + row * (CELL + GAP)) / scale)
		SetLayer(button, strata, level, true, true)
		Meta(button, "SetAlpha")(button, 1)
	end
	if #shown == 0 then
		emptyText:Show()
		panel:SetSize(180, 40)
	else
		emptyText:Hide()
		panel:SetSize(PAD * 2 + cols * CELL + (cols - 1) * GAP, PAD * 2 + rows * CELL + (rows - 1) * GAP)
	end
end

local function Scan()
	if not db then return end
	local found = false
	for _, frame in ipairs(Candidates()) do
		if not collected[frame] then
			local ok, why = pcall(WhyNot, frame)
			if ok and why == nil then
				Grab(frame)
				found = true
			end
		end
	end
	if found then Layout() end
end

-- the dropdown opens away from the screen edge the XNMM button is closest to
local function PlacePanel()
	panel:ClearAllPoints()
	local x, y = mainButton:GetCenter()
	local scale = mainButton:GetEffectiveScale() / UIParent:GetEffectiveScale()
	local top = y * scale > UIParent:GetHeight() / 2
	local right = x * scale > UIParent:GetWidth() / 2
	local point = (top and "TOP" or "BOTTOM") .. (right and "RIGHT" or "LEFT")
	local relative = (top and "BOTTOM" or "TOP") .. (right and "LEFT" or "RIGHT")
	panel:SetPoint(point, mainButton, relative, right and 4 or -4, top and 4 or -4)
end

local function TogglePanel()
	if panel:IsShown() then
		panel:Hide()
	else
		Scan()
		Layout()
		PlacePanel()
		panel.away = 0
		panel:Show()
	end
end

local function PlaceMainButton()
	local angle = math.rad(db.angle)
	local radius = Minimap:GetWidth() / 2 + 10
	mainButton:ClearAllPoints()
	mainButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function DragUpdate()
	local mx, my = Minimap:GetCenter()
	local px, py = GetCursorPosition()
	local scale = Minimap:GetEffectiveScale()
	db.angle = math.deg(math.atan2(py / scale - my, px / scale - mx)) % 360
	PlaceMainButton()
end

local function CreateMainButton()
	local b = CreateFrame("Button", "XNMMButton", Minimap)
	b:SetSize(31, 31)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(8)
	b:RegisterForClicks("AnyUp")
	b:RegisterForDrag("LeftButton")
	b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local background = b:CreateTexture(nil, "BACKGROUND")
	background:SetSize(20, 20)
	background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	background:SetPoint("TOPLEFT", 7, -5)
	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetSize(17, 17)
	icon:SetTexture("Interface\\Icons\\INV_Misc_Bag_08")
	icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
	icon:SetPoint("TOPLEFT", 7, -6)
	b.icon = icon
	local border = b:CreateTexture(nil, "OVERLAY")
	border:SetSize(53, 53)
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetPoint("TOPLEFT")

	b:SetScript("OnClick", function(_, mouse)
		if mouse == "RightButton" then
			Scan()
			Print(#order .. " addon button" .. (#order == 1 and "" or "s") .. " in the dropdown. /xnmm help for the commands.")
		else
			TogglePanel()
		end
	end)
	b:SetScript("OnMouseDown", function() icon:SetPoint("TOPLEFT", 8, -7) end)
	b:SetScript("OnMouseUp", function() icon:SetPoint("TOPLEFT", 7, -6) end)
	b:SetScript("OnDragStart", function(self)
		if db.locked then return end
		self:SetScript("OnUpdate", DragUpdate)
	end)
	b:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil)
		icon:SetPoint("TOPLEFT", 7, -6)
	end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:AddLine("XNMM")
		GameTooltip:AddLine("Left-click: your addon buttons (" .. #order .. ")", 1, 1, 1)
		GameTooltip:AddLine("Right-click: look for new buttons", 1, 1, 1)
		if not db.locked then GameTooltip:AddLine("Drag: move around the minimap", 1, 1, 1) end
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	mainButton = b
end

-- the first list of the old dropdown menus, and of the library copies of them some addons bring
local DROPDOWN_LISTS = {"DropDownList1", "L_DropDownList1", "Lib_DropDownList1"}

-- true while a right-click menu or dropdown menu is open anywhere (old style or new style)
local function MenuOpen()
	for _, name in ipairs(DROPDOWN_LISTS) do
		local list = _G[name]
		if type(list) == "table" and type(list.IsShown) == "function" and list:IsShown() then return true end
	end
	local manager = type(Menu) == "table" and type(Menu.GetManager) == "function" and Menu.GetManager()
	if type(manager) == "table" then
		if type(manager.IsAnyMenuOpen) == "function" then
			if manager:IsAnyMenuOpen() then return true end
		elseif type(manager.GetOpenMenu) == "function" then
			if manager:GetOpenMenu() then return true end
		end
	end
	return false
end

local function CreatePanel()
	local p = CreateFrame("Frame", "XNMMPanel", UIParent, "BackdropTemplate")
	p:SetFrameStrata("DIALOG")
	p:SetClampedToScreen(true)
	p:EnableMouse(true)
	p:SetBackdrop({
		bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
		edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
		tile = true, tileSize = 16, edgeSize = 16,
		insets = {left = 4, right = 4, top = 4, bottom = 4},
	})
	p:SetBackdropColor(0.05, 0.03, 0.08, 0.92)
	p:SetBackdropBorderColor(0.56, 0.44, 1)
	p:Hide()
	emptyText = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	emptyText:SetPoint("CENTER")
	emptyText:SetText("No addon minimap buttons yet")
	-- closes when the mouse has been away from it and the XNMM button for a moment; not while a menu is open
	-- (a button's right-click menu sits outside the dropdown), the moment starts again when the menu closes
	p:SetScript("OnUpdate", function(self, elapsed)
		if db.stay then return end
		local near = self:IsMouseOver() or mainButton:IsMouseOver()
		if not near then
			local ok, open = pcall(MenuOpen)
			near = ok and open
		end
		if near then
			self.away = 0
		else
			self.away = (self.away or 0) + elapsed
			if self.away > CLOSE_DELAY then self:Hide() end
		end
	end)
	table.insert(UISpecialFrames, "XNMMPanel") -- Escape closes it
	panel = p
end

local function FindByName(name)
	if not name or name == "" then return nil end
	local frame = _G[name]
	if type(frame) == "table" and type(frame.GetObjectType) == "function" then return frame, name end
	-- not a frame name: try the common minimap button library's button by its addon name
	frame = _G["LibDBIcon10_" .. name]
	if type(frame) == "table" then return frame, "LibDBIcon10_" .. name end
	return nil
end

local function List()
	Print("in the dropdown:")
	if #order == 0 then Print("  (none)") end
	for _, button in ipairs(order) do
		Print("  " .. button:GetName() .. (button:IsShown() and "" or " (hidden by its addon)"))
	end
	local left = {}
	for _, frame in ipairs(Candidates()) do
		if not collected[frame] then
			local ok, why = pcall(WhyNot, frame)
			local name = frame:GetName()
			if ok and name and why ~= "Blizzard" and why ~= "no name" and why ~= "XNMM itself"
				and why ~= "holds the minimap" and why ~= "not a frame" then
				table.insert(left, name .. ": " .. why)
			end
		end
	end
	if #left > 0 then
		Print("left on the minimap (/xnmm add <name> to collect one):")
		table.sort(left)
		for _, line in ipairs(left) do Print("  " .. line) end
	end
end

local function Help()
	Print("commands:")
	Print("  /xnmm - open or close the dropdown")
	Print("  /xnmm list - which buttons are collected, and which were left on the minimap")
	Print("  /xnmm ignore <name> - put a button back on the minimap (name from /xnmm list)")
	Print("  /xnmm add <name> - collect a button XNMM missed")
	Print("  /xnmm cols <n> - buttons per row (now " .. db.cols .. ")")
	Print("  /xnmm stay - keep the dropdown open until you click XNMM again (now " .. (db.stay and "on" or "off") .. ")")
	Print("  /xnmm lock - lock or unlock the XNMM button (now " .. (db.locked and "locked" or "unlocked") .. ")")
	Print("  /xnmm reset - XNMM button back to its spot, 5 per row, ignore and add lists cleared")
end

local function Slash(text)
	local command, rest = (text or ""):match("^%s*(%S*)%s*(.-)%s*$")
	command = command:lower()
	if command == "" then
		TogglePanel()
	elseif command == "list" then
		Scan()
		List()
	elseif command == "ignore" then
		local frame, name = FindByName(rest)
		if not frame then Print("no frame called \"" .. rest .. "\" (see /xnmm list)") return end
		if db.ignore[name] then
			db.ignore[name] = nil
			Scan()
			Print(name .. " is collected again")
		else
			db.ignore[name] = true
			db.add[name] = nil
			Release(frame)
			Layout()
			Print(name .. " stays on the minimap now (/xnmm ignore " .. name .. " again to undo)")
		end
	elseif command == "add" then
		local frame, name = FindByName(rest)
		if not frame then Print("no frame called \"" .. rest .. "\" (see /xnmm list)") return end
		local why = Refuse(frame, name)
		if why then Print(name .. " can't go in the dropdown (" .. why .. ")") return end
		db.ignore[name] = nil
		Grab(frame)
		if not collected[frame] then Print("XNMM couldn't move " .. name) return end
		db.add[name] = true
		Layout()
		Print(name .. " is in the dropdown now")
	elseif command == "cols" then
		local n = tonumber(rest)
		if not n or n < 1 then Print("usage: /xnmm cols 5") return end
		db.cols = math.floor(n)
		Layout()
		Print(db.cols .. " buttons per row")
	elseif command == "stay" then
		db.stay = not db.stay
		Print(db.stay and "the dropdown stays open until you click XNMM again" or "the dropdown closes when the mouse leaves it")
	elseif command == "lock" then
		db.locked = not db.locked
		Print(db.locked and "XNMM button locked" or "XNMM button unlocked: drag it around the minimap")
	elseif command == "reset" then
		for _, button in ipairs({unpack(order)}) do Release(button) end
		XNMMDB = CopyTable(DEFAULTS)
		db = XNMMDB
		PlaceMainButton()
		Scan()
		Layout()
		Print("reset")
	else
		Help()
	end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, addon)
	if event == "ADDON_LOADED" then
		if addon == "XNMM" then
			XNMMDB = XNMMDB or {}
			for key, value in pairs(DEFAULTS) do
				if XNMMDB[key] == nil then XNMMDB[key] = type(value) == "table" and {} or value end
			end
			db = XNMMDB
		elseif db and mainButton then
			C_Timer.After(1, Scan) -- addons loaded later on (load on demand)
		end
	elseif event == "PLAYER_LOGIN" then
		CreatePanel()
		CreateMainButton()
		PlaceMainButton()
		Scan()
		-- addons that make their button a little after login
		C_Timer.After(1, Scan)
		C_Timer.After(5, Scan)
		C_Timer.After(15, Scan)
		local ldbi = LibStub and LibStub("LibDBIcon-1.0", true)
		if ldbi and ldbi.RegisterCallback then
			ldbi.RegisterCallback(events, "LibDBIcon_IconCreated", function() C_Timer.After(0, Scan) end)
		end
		Minimap:HookScript("OnSizeChanged", PlaceMainButton)
	end
end)

SLASH_XNMM1 = "/xnmm"
SlashCmdList.XNMM = Slash
