-- SPDX-License-Identifier: MIT
-- More of the stand-in client for TipTrail: the mouse, Edit Mode and the newer
-- templates of the settings window (as in the author's other addons), then the
-- tooltips' frame art and the game's styling of it, the tooltip data processor,
-- units in the world, world objects, gathering spells, loot, the color picker
-- and item data. Loaded after mock_base.lua.

-- type() of a secret value is the type of what it hides.
local baseType = type
function type(value)
	if M.IsSecret(value) then
		return baseType(value.secretValue)
	end
	return baseType(value)
end

-- ---------------------------------------------------------------------------
-- Widgets: extra methods
-- ---------------------------------------------------------------------------

local function ClassOf(obj)
	return getmetatable(obj)
end

local sampleTexture = UIParent:CreateTexture()
local sampleFont = UIParent:CreateFontString()
local Texture = ClassOf(sampleTexture)
local FontString = ClassOf(sampleFont)
local frameClasses = {}
for _, kind in ipairs({ "Frame", "Button", "CheckButton", "Slider", "GameTooltip" }) do
	local f = CreateFrame(kind)
	f:Hide()
	frameClasses[#frameClasses + 1] = ClassOf(f)
end

function Texture:SetVertexColor(r, g, b, a) self.vertexColor = { r, g, b, a or 1 } end
function FontString:SetTextColor(r, g, b, a) self.textColor = { r, g, b, a } end
function FontString:GetTextColor() local c = self.textColor or { 1, 1, 1, 1 }; return c[1], c[2], c[3], c[4] end

-- UIPanelButtonTemplate: a plain button with SetText.
local applyTemplate = M.ApplyTemplate
function M.ApplyTemplate(frame, name)
	if name == "UIPanelButtonTemplate" then
		return
	end
	return applyTemplate(frame, name)
end

-- ---------------------------------------------------------------------------
-- The mouse
-- ---------------------------------------------------------------------------
-- M.mouseOver: the frame (or region) the mouse is over; it is also over that
-- frame's ancestors. M.focus: what the game says has the mouse (GetMouseFoci),
-- usually the same frame; something lying on top of it otherwise.

-- In the game a frame's IsMouseOver is its own rectangle. Children usually lie
-- inside it (a bar's buttons), so the mouse over a child is over its parent too;
-- a frame marked ownRectOnly has children elsewhere (the damage meter's windows).
local function IsMouseOver(self)
	local f = M.mouseOver
	while f do
		if f == self then return true end
		if self.ownRectOnly then return false end
		f = f.parent
	end
	return false
end
Texture.IsMouseOver = IsMouseOver
for _, class in ipairs(frameClasses) do
	class.IsMouseOver = IsMouseOver
end

function GetMouseFoci()
	local focus = M.focus
	if focus == nil then focus = M.mouseOver end
	if focus == nil then return {} end
	return { focus }
end

function M.Hover(frame, focus)
	M.mouseOver = frame
	M.focus = focus
end
function M.Unhover()
	M.mouseOver = nil
	M.focus = nil
end

-- The player drags a window's resize grip until the window is w x h: the
-- mouse goes down on the grip (the window must start sizing from its corner),
-- the size follows the mouse within the window's bounds, the mouse comes up.
function M.DragResize(frame, grip, w, h)
	local down = grip:GetScript("OnMouseDown")
	assert(down, "DragResize: the grip has no OnMouseDown")
	down(grip, "LeftButton")
	assert(frame.sizing == "BOTTOMRIGHT", "DragResize: the window did not start sizing from its corner")
	local minW, minH, maxW, maxH = frame:GetResizeBounds()
	if frame.bounds then
		w = math.max(minW, math.min(maxW, w))
		h = math.max(minH, math.min(maxH, h))
	end
	frame:SetSize(w, h)
	local up = grip:GetScript("OnMouseUp")
	if up then up(grip, "LeftButton") end
	assert(not frame.sizing, "DragResize: the window kept sizing after the mouse came up")
end

-- ---------------------------------------------------------------------------
-- The newer UI pieces: atlases, Edit Mode, the portrait frame, tab system,
-- minimal slider and dropdown menu templates. M.UseLegacyClient() takes them
-- away, as on a client without them.
-- ---------------------------------------------------------------------------

M.atlases = {
	["checkbox-minimal"] = { 30, 29 },
	["checkmark-minimal"] = { 30, 29 },
	["Options_HorizontalDivider"] = { 380, 2 },
}
C_Texture = {}
function C_Texture.GetAtlasInfo(name)
	local a = not M.noAtlases and M.atlases[name]
	if a then
		return { width = a[1], height = a[2], file = 12345, leftTexCoord = 0, rightTexCoord = 1, topTexCoord = 0, bottomTexCoord = 1 }
	end
	return nil
end

function Texture:SetAtlas(name, useSize)
	assert(rawtype(name) == "string", "SetAtlas: no name")
	assert(M.atlases[name], "SetAtlas: atlas not known to the client: " .. name)
	self.atlas = name
	self.texture = nil
	local a = M.atlases[name]
	if useSize and a then
		self.width, self.height = a[1], a[2]
	end
	return true
end
function Texture:GetAtlas() return self.atlas end

local Frame = ClassOf(CreateFrame("Frame"))
local Button = ClassOf(CreateFrame("Button"))
local CheckButton = ClassOf(CreateFrame("CheckButton"))
function Button:SetNormalAtlas(a) self.normalAtlas = a end
function Button:SetPushedAtlas(a) self.pushedAtlas = a end
function Button:SetFontObject(f) self.font = f end
function CheckButton:SetCheckedTexture(t) self.checkedTexture = t end
CheckButton.SetNormalAtlas, CheckButton.SetPushedAtlas = Button.SetNormalAtlas, Button.SetPushedAtlas
for _, class in ipairs(frameClasses) do
	class.IsForbidden = function(self)
		if self.secretForbidden then return M.Secret(false) end
		if M.forbiddenNil and not self.forbidden then return nil end -- a client that answers nil for "no"
		return self.forbidden == true
	end
end

local function NewClass(name, base)
	local class = { __type = name, __is = { [name] = true } }
	for k, v in pairs(base) do
		if class[k] == nil and k ~= "__type" and k ~= "__is" and k ~= "__index" then class[k] = v end
	end
	for k in pairs(base.__is) do class.__is[k] = true end
	class.__index = class
	return class
end

-- Dropdown buttons: SetupMenu's generator is run into a list of radios; the
-- text is the chosen radio's, or the default text when none is chosen.
local DropdownButton = NewClass("DropdownButton", Button)
function DropdownButton:SetDefaultText(text) self.defaultText = text end
function DropdownButton:SetupMenu(generator)
	self.generator = generator
	if self:IsShown() then self:GenerateMenu() end
end
local function UpdateText(self)
	self.text = nil
	for _, r in ipairs(self.radios) do
		if r.isSelected(r.data) then self.text = r.text end
	end
	if self.text == nil then self.text = self.defaultText end
end
function DropdownButton:GenerateMenu()
	local radios = {}
	local root = {}
	function root:CreateRadio(text, isSelected, setSelected, data)
		radios[#radios + 1] = { text = text, isSelected = isSelected, setSelected = setSelected, data = data }
	end
	self.generator(self, root)
	self.radios = radios
	UpdateText(self)
	self.generated = (self.generated or 0) + 1
end
function DropdownButton:IsMenuOpen() return self.menuOpen == true end
-- The player opens the menu and picks the radio with this text.
function M.PickMenu(dropdown, text)
	dropdown:GenerateMenu()
	dropdown.menuOpen = true
	local found = false
	for _, r in ipairs(dropdown.radios) do
		if r.text == text then
			found = true
			r.setSelected(r.data)
		end
	end
	assert(found, "PickMenu: no choice called " .. tostring(text))
	dropdown.menuOpen = false
	UpdateText(dropdown)
end

local rawCreateFrame = CreateFrame
local extraClasses = { DropdownButton = DropdownButton }
function CreateFrame(kind, name, parent, template)
	if M.failFrames and name and M.failFrames[name] then
		error("CreateFrame failed for " .. name)
	end
	local class = extraClasses[kind]
	if not class then
		return rawCreateFrame(kind, name, parent, template)
	end
	local frame = setmetatable({ name = name, parent = parent, template = template, shown = true }, class)
	M.frames[#M.frames + 1] = frame
	if name then _G[name] = frame end
	if template then
		for t in string.gmatch(template, "[^,%s]+") do M.ApplyTemplate(frame, t) end
	end
	return frame
end

-- EventRegistry: callbacks by event, called with their owner first.
EventRegistry = { callbacks = {} }
function EventRegistry:RegisterCallback(event, fn, owner)
	assert(rawtype(event) == "string" and rawtype(fn) == "function", "RegisterCallback: bad arguments")
	self.callbacks[event] = self.callbacks[event] or {}
	self.callbacks[event][owner or fn] = fn
	return owner
end
function EventRegistry:TriggerEvent(event, ...)
	for owner, fn in pairs(self.callbacks[event] or {}) do
		fn(owner, ...)
	end
end
function M.EnterEditMode()
	M.editMode = true
	EventRegistry:TriggerEvent("EditMode.Enter")
end
function M.ExitEditMode()
	M.editMode = false
	EventRegistry:TriggerEvent("EditMode.Exit")
end

-- The newer templates.
MinimalSliderWithSteppersMixin = {
	Event = { OnValueChanged = "OnValueChanged", OnInteractStart = "OnInteractStart", OnInteractEnd = "OnInteractEnd" },
	Label = { Left = 1, Right = 2, Top = 3, Min = 4, Max = 5 },
}
local modern = {}
modern.ButtonFrameTemplate = function(f)
	f.Inset = CreateFrame("Frame", nil, f)
	f.PortraitContainer = CreateFrame("Frame", nil, f)
	f.PortraitContainer.portrait = f.PortraitContainer:CreateTexture()
	f.TitleContainer = CreateFrame("Frame", nil, f)
	f.TitleContainer.TitleText = f.TitleContainer:CreateFontString(nil, "OVERLAY")
	f.CloseButton = CreateFrame("Button", nil, f)
	f.CloseButton:SetScript("OnClick", function() error("the game's close button: HideUIPanel") end)
	f.SetTitle = function(self, text) self.TitleContainer.TitleText:SetText(text) end
	f.SetPortraitToAsset = function(self, texture) self.PortraitContainer.portrait:SetTexture(texture) end
	f.SetPortraitTexCoord = function(self, ...) self.PortraitContainer.portrait:SetTexCoord(...) end
end
modern.TabSystemTemplate = function(f)
	f.tabs = {}
	function f:AddTab(text)
		local tab = CreateFrame("Button", nil, self)
		tab:SetText(text)
		local id = #self.tabs + 1
		tab:SetScript("OnClick", function() self:SetTab(id, true) end)
		self.tabs[id] = tab
		return id
	end
	function f:SetTabSelectedCallback(fn) self.callback = fn end
	function f:SetTab(id, user)
		if not self.callback(id, user) then
			self.selected = id
			for i, tab in ipairs(self.tabs) do tab:SetEnabled(i ~= id) end
		end
	end
end
modern.MinimalSliderWithSteppersTemplate = function(f)
	f.Slider = CreateFrame("Slider", nil, f)
	f.Back = CreateFrame("Button", nil, f)
	f.Forward = CreateFrame("Button", nil, f)
	f.LeftText = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	f.RightText = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	f.Labels = { f.LeftText, f.RightText }
	f.callbacks = {}
	function f:RegisterCallback(event, fn, owner) self.callbacks[event] = { fn, owner } end
	function f:Init(value, lo, hi, steps, formatters)
		self.Slider:SetMinMaxValues(lo, hi)
		self.Slider:SetValueStep((hi - lo) / steps)
		self.steps = steps
		self.formatters = formatters
		self.Slider:SetValue(value)
		self:FormatValue(value)
		self.Slider:SetScript("OnValueChanged", function(_, v)
			self:FormatValue(v)
			local cb = self.callbacks.OnValueChanged
			if cb then cb[1](cb[2], v) end
		end)
	end
	function f:FormatValue(v)
		for id, fmt in pairs(self.formatters or {}) do
			if self.Labels[id] then self.Labels[id]:SetText(fmt(v)) end
		end
	end
	function f:SetValue(v) self.Slider:SetValue(v) end
	function f:GetValue() return self.Slider:GetValue() end
end
modern.WowStyle1DropdownTemplate = function(f)
	assert(getmetatable(f).__type == "DropdownButton", "WowStyle1DropdownTemplate is a DropdownButton template")
end
local applyTemplate2 = M.ApplyTemplate
function M.ApplyTemplate(frame, name)
	if modern[name] then
		assert(not M.legacy, "CreateFrame: Couldn't find inherited node \"" .. name .. "\"")
		return modern[name](frame)
	end
	return applyTemplate2(frame, name)
end

function M.UseLegacyClient()
	M.legacy = true
	M.noAtlases = true
	MinimalSliderWithSteppersMixin = nil
	AddonCompartmentFrame = nil -- an older minimap: the button's ring art drawn at its older size
end

-- The newer minimap has the addon compartment button (WoW Forever does: dump).
AddonCompartmentFrame = CreateFrame("Button", "AddonCompartmentFrame", UIParent)

-- ---------------------------------------------------------------------------
-- Tooltips: their frame art (a nine-slice: a center and a border) and the
-- game's styling of it
-- ---------------------------------------------------------------------------
-- SharedTooltip_SetBackdropStyle(tooltip, style, embedded) colors the art: the
-- game's plain look (style nil) or a special one. The game calls it when a
-- tooltip is made, each time it hides (GameTooltip_OnHide), and for items with
-- their own style.

M.GAME_CENTER = { 0.09, 0.09, 0.19, 1 } -- the plain look's background (a stand-in value)
M.GAME_BORDER = { 1, 1, 1, 1 }
M.SPECIAL_CENTER = { 0.3, 0.1, 0.3, 1 } -- a special style's

local function NineSlice(parent)
	local slice = CreateFrame("Frame", nil, parent)
	slice.center = { 0, 0, 0, 1 }
	slice.border = { 0, 0, 0, 1 }
	function slice:SetCenterColor(r, g, b, a)
		assert(not M.IsSecret(r) and rawtype(r) == "number" and rawtype(g) == "number" and rawtype(b) == "number", "SetCenterColor: numbers")
		self.center = { r, g, b, a or 1 }
		self.centerSets = (self.centerSets or 0) + 1
	end
	function slice:GetCenterColor() return self.center[1], self.center[2], self.center[3], self.center[4] end
	function slice:SetBorderColor(r, g, b, a)
		assert(not M.IsSecret(r) and rawtype(r) == "number" and rawtype(g) == "number" and rawtype(b) == "number", "SetBorderColor: numbers")
		self.border = { r, g, b, a or 1 }
	end
	function slice:GetBorderColor() return self.border[1], self.border[2], self.border[3], self.border[4] end
	return slice
end

function SharedTooltip_SetBackdropStyle(self, style, embedded)
	if embedded or self.IsEmbedded then
		self.NineSlice:Hide()
	else
		self.NineSlice:Show()
	end
	local c = style and M.SPECIAL_CENTER or M.GAME_CENTER
	self.NineSlice:SetCenterColor(c[1], c[2], c[3], 1)
	self.NineSlice:SetBorderColor(M.GAME_BORDER[1], M.GAME_BORDER[2], M.GAME_BORDER[3], M.GAME_BORDER[4])
	self.styledAs = style
end

local tooltipNames = { "GameTooltip", "ShoppingTooltip1", "ShoppingTooltip2", "ItemRefTooltip", "EmbeddedItemTooltip" }
ShoppingTooltip1 = CreateFrame("GameTooltip", "ShoppingTooltip1", UIParent)
ShoppingTooltip2 = CreateFrame("GameTooltip", "ShoppingTooltip2", UIParent)
ItemRefTooltip = CreateFrame("GameTooltip", "ItemRefTooltip", UIParent)
EmbeddedItemTooltip.IsEmbedded = true
for _, name in ipairs(tooltipNames) do
	local tip = _G[name]
	tip.NineSlice = NineSlice(tip)
	tip:Hide()
	SharedTooltip_SetBackdropStyle(tip, nil, tip.IsEmbedded) -- as at the game's OnLoad
	-- GameTooltip_OnHide: back to the plain look each time it hides.
	tip:SetScript("OnHide", function(self)
		if SharedTooltip_SetBackdropStyle then -- a scenario may take it away
			SharedTooltip_SetBackdropStyle(self, nil, self.IsEmbedded)
		end
	end)
end

-- What the game shows next for an item with a style of its own (a special backdrop).
function M.ShowSpecialItem(owner, text)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetText(text or "A legendary")
	GameTooltip:Show()
	SharedTooltip_SetBackdropStyle(GameTooltip, { layoutType = "TooltipAzeriteLayout" })
end

-- The tooltip's own lines: AddDoubleLine keeps both sides.
local Tooltip = getmetatable(GameTooltip)
-- Its security can be a secret value (M.secretSecurity), as mock_base.lua had it.
local baseForbidden = Tooltip.IsForbidden
function Tooltip:IsForbidden()
	if self == GameTooltip and M.secretSecurity then return M.Secret(false) end
	return baseForbidden(self)
end
function Tooltip:AddDoubleLine(left, right, lr, lg, lb, rr, rg, rb)
	self.lines = self.lines or {}
	self.lines[#self.lines + 1] = tostring(left) .. "  " .. tostring(right)
	self.doubles = self.doubles or {}
	self.doubles[#self.lines] = { left = left, right = right, lcolor = { lr, lg, lb }, rcolor = { rr, rg, rb } }
end
function Tooltip:GetUnit()
	if self.unit then
		local u = M.units[self.unit]
		return u and u.name, self.unit
	end
	return nil
end
local setOwner = Tooltip.SetOwner
function Tooltip:SetOwner(...)
	self.unit = nil
	self.doubles = {}
	self.processed = nil
	return setOwner(self, ...)
end
local clearLines = Tooltip.ClearLines
function Tooltip:ClearLines()
	self.doubles = {}
	return clearLines(self)
end
function Tooltip:Show()
	local was = self.shown ~= false
	self.shown = true
	self.showCount = (self.showCount or 0) + 1
	if not was and self.scripts and self.scripts.OnShow then self.scripts.OnShow(self) end
end
function Tooltip:GetName() return self.name end
for _, name in ipairs(tooltipNames) do
	_G[name .. "TextLeft1"] = { GetText = function() local t = _G[name]; return t.lines and t.lines[1] end }
end

-- ---------------------------------------------------------------------------
-- The tooltip data processor (TooltipDataHandler.lua): post-calls by tooltip
-- type run after the game's lines, before the tooltip shows.
-- ---------------------------------------------------------------------------

Enum.TooltipDataType = { Item = 0, Spell = 1, Unit = 2, Corpse = 3, Object = 4 }
TooltipDataProcessor = { AllTypes = "ALL", post = {} }
function TooltipDataProcessor.AddTooltipPostCall(tooltipType, fn)
	assert(tooltipType ~= nil and rawtype(fn) == "function", "AddTooltipPostCall: bad arguments")
	TooltipDataProcessor.post[tooltipType] = TooltipDataProcessor.post[tooltipType] or {}
	table.insert(TooltipDataProcessor.post[tooltipType], fn)
end
-- The game's ProcessInfo, shortened: the lines, the post-calls, then Show.
function M.ProcessInfo(tooltip, data)
	tooltip:ClearLines()
	for _, line in ipairs(data.lines or {}) do
		tooltip:AddLine(line.leftText)
	end
	local fns = TooltipDataProcessor and TooltipDataProcessor.post and TooltipDataProcessor.post[data.type]
	for _, fn in ipairs(fns or {}) do
		local ok, err = pcall(fn, tooltip, data)
		if not ok then geterrorhandler()(err) end
	end
	tooltip.processed = data
	tooltip:Show()
end
function M.NoTooltipProcessor()
	TooltipDataProcessor = nil
end

-- GameTooltipDataMixin:SetWorldCursor, with the data the game would give: a
-- unit (M.worldUnit, a token in M.units) or an object (M.worldObject).
rawset(GameTooltip, "SetWorldCursor", function(self, anchorType, parent)
	parent = parent or UIParent
	if anchorType == Enum.WorldCursorAnchorType.Default then
		GameTooltip_SetDefaultAnchor(self, parent)
	elseif anchorType == Enum.WorldCursorAnchorType.Cursor then
		self:SetOwner(UIParent, "ANCHOR_CURSOR")
	elseif anchorType == Enum.WorldCursorAnchorType.Nameplate then
		self:SetOwner(parent, "ANCHOR_NONE")
		self:SetPoint("BOTTOM", M.nameplate or UIParent, "TOP", 0, 10)
	end
	local data
	if M.worldUnit then
		local u = M.units[M.worldUnit]
		self.unit = M.worldUnit
		-- When the game hides who it is (some instances), the data's GUID is hidden too.
		local guid = u.guid
		if u.secretGUID then guid = M.Secret(u.guid) end
		data = { type = Enum.TooltipDataType.Unit, guid = guid, lines = { { leftText = u.name } } }
	elseif M.worldObject then
		local o = M.worldObject
		data = { type = Enum.TooltipDataType.Object, guid = o.guid, lines = { { leftText = o.name } } }
	elseif M.worldData then
		data = { type = Enum.TooltipDataType.Object, lines = { { leftText = M.worldData } } }
	end
	if data then
		M.ProcessInfo(self, data)
	elseif self:IsShown() then
		self:FadeOut()
	end
end)

-- ---------------------------------------------------------------------------
-- Units: M.units[token] = { guid, name, level, ctype, player, secretGUID }
-- ---------------------------------------------------------------------------

M.units = {}
local function UnitData(token)
	return M.units[token]
end
function UnitGUID(token)
	local u = UnitData(token)
	if not u then return nil end
	if u.secretGUID then return M.Secret(u.guid) end
	return u.guid
end
function UnitLevel(token) local u = UnitData(token); return u and u.level or 0 end
function UnitCreatureType(token)
	local u = UnitData(token)
	if not u or not u.ctype then return nil end
	local names = { "Beast", "Dragonkin", "Demon", "Elemental", "Giant", "Undead", "Humanoid" }
	return names[u.ctype] or "Other", u.ctype
end
function UnitIsPlayer(token) local u = UnitData(token); return u ~= nil and u.player == true end
function UnitExists(token) return UnitData(token) ~= nil end

local guidCount = 0
-- A creature's GUID, as the game writes them.
function M.CreatureGUID(id, spawn)
	guidCount = guidCount + 1
	return string.format("Creature-0-4372-0-1-%d-%010X", id, spawn or guidCount)
end
function M.ObjectGUID(id, spawn)
	guidCount = guidCount + 1
	return string.format("GameObject-0-4372-0-1-%d-%010X", id, spawn or guidCount)
end

-- The mouse goes over a creature in the world.
function M.HoverMob(mob)
	M.units.mouseover = mob
	M.worldObject, M.worldData = nil, nil
	M.worldUnit = "mouseover"
	GameTooltip:SetWorldCursor(Enum.WorldCursorAnchorType.Default)
end
-- ... over a world object (a pool, a vein, an herb, the fishing bobber).
function M.HoverObject(name, guid)
	M.units.mouseover = nil
	M.worldUnit, M.worldData = nil, nil
	M.worldObject = { name = name, guid = guid }
	GameTooltip:SetWorldCursor(Enum.WorldCursorAnchorType.Default)
end
-- ... and away (the tooltip fades).
function M.LeaveAll()
	M.units.mouseover = nil
	M.worldUnit, M.worldObject, M.worldData = nil, nil, nil
	GameTooltip:SetWorldCursor(Enum.WorldCursorAnchorType.None)
end
-- A unit frame's tooltip (the target frame): SetUnit, in the corner.
function M.HoverUnitFrame(owner, token)
	local u = M.units[token]
	GameTooltip_SetDefaultAnchor(GameTooltip, owner)
	GameTooltip.unit = token
	M.ProcessInfo(GameTooltip, { type = Enum.TooltipDataType.Unit, guid = u.guid, lines = { { leftText = u.name } } })
end

-- ---------------------------------------------------------------------------
-- Gathering spells and loot
-- ---------------------------------------------------------------------------

M.spellNames = {
	[8613] = "Skinning", [8617] = "Skinning", [8618] = "Skinning", [10768] = "Skinning",
	[2575] = "Mining", [2576] = "Mining", [3564] = "Mining", [10248] = "Mining",
	[2366] = "Herb Gathering", [2368] = "Herb Gathering", [3570] = "Herb Gathering", [11993] = "Herb Gathering",
	[7620] = "Fishing", [7731] = "Fishing", [7732] = "Fishing", [18248] = "Fishing",
	[921] = "Pick Pocket",
	[133] = "Fireball",
}
C_Spell = {}
function C_Spell.GetSpellName(id)
	assert(rawtype(id) == "number", "GetSpellName: a number")
	return M.spellNames[id]
end

local castCount = 0
-- The player starts casting: UNIT_SPELLCAST_SENT(unit, target, castGUID, spellID).
function M.CastSent(spellID, target)
	castCount = castCount + 1
	local cast = "Cast-3-4372-0-1-" .. spellID .. "-" .. string.format("%010X", castCount)
	M.Fire("UNIT_SPELLCAST_SENT", "player", target, cast, spellID)
	return cast
end
function M.CastFailed(cast, interrupted)
	M.Fire(interrupted and "UNIT_SPELLCAST_INTERRUPTED" or "UNIT_SPELLCAST_FAILED", "player", cast, 0)
end

-- M.loot = { fishing, slots = { { id, name, qty, quality, icon, source, money } } }
M.loot = nil
function GetNumLootItems() return M.loot and #M.loot.slots or 0 end
local function Slot(i)
	assert(rawtype(i) == "number", "Usage: loot slot")
	return M.loot and M.loot.slots[i]
end
function GetLootSlotLink(i)
	local s = Slot(i)
	if not s or s.money then return nil end
	return "|cffffffff|Hitem:" .. s.id .. "::::::::60:::::|h[" .. s.name .. "]|h|r"
end
function GetLootSlotInfo(i)
	local s = Slot(i)
	if not s then return nil end
	if s.money then return 133784, "12 Silver", 0, nil, 0, false, false, nil, false end
	return s.icon or 134400, s.name, s.qty or 1, nil, s.quality or 1, false, false, nil, true
end
function GetLootSourceInfo(i)
	local s = Slot(i)
	if not s then return nil end
	if M.loot.secretSource then return M.Secret(s.source), s.qty end
	return s.source, s.qty or 1
end
function IsFishingLoot() return M.loot ~= nil and M.loot.fishing == true end

-- A loot window opens (LOOT_READY, then LOOT_OPENED), and closes unless asked not to.
function M.Loot(loot, keepOpen)
	M.loot = loot
	M.Fire("LOOT_READY", false)
	M.Fire("LOOT_OPENED", false, false)
	if not keepOpen then
		M.CloseLoot()
	end
end
function M.CloseLoot()
	M.loot = nil
	M.Fire("LOOT_CLOSED")
end

-- The player's zone (C_Map).
M.mapID = 1429
C_Map = {}
function C_Map.GetBestMapForUnit(token)
	if token == "player" then return M.mapID end
	return nil
end

-- ---------------------------------------------------------------------------
-- Items, and the color picker
-- ---------------------------------------------------------------------------

M.itemNames = { [2318] = "Light Leather", [783] = "Light Hide", [2934] = "Ruined Leather Scraps" }
C_Item = {}
function C_Item.GetItemNameByID(id) return M.itemNames[id] end
function C_Item.GetItemIconByID(id) return 134400 end
function C_Item.GetItemQualityColor(q)
	local colors = { [0] = { 0.62, 0.62, 0.62 }, [1] = { 1, 1, 1 }, [2] = { 0.12, 1, 0 }, [3] = { 0, 0.44, 0.87 } }
	local c = colors[q] or { 1, 1, 1 }
	return c[1], c[2], c[3], "ffffffff"
end

ColorPickerFrame = CreateFrame("Frame", "ColorPickerFrame", UIParent)
ColorPickerFrame:Hide()
function ColorPickerFrame:SetupColorPickerAndShow(info)
	assert(rawtype(info.swatchFunc) == "function", "SetupColorPickerAndShow: swatchFunc")
	self.info = info
	self.previousValues = { r = info.r, g = info.g, b = info.b, a = info.opacity }
	self.color = { info.r, info.g, info.b }
	self:Show()
end
function ColorPickerFrame:GetColorRGB() return self.color[1], self.color[2], self.color[3] end
-- The player drags the picker to a color (the game calls swatchFunc as it moves).
function M.PickColor(r, g, b)
	ColorPickerFrame.color = { r, g, b }
	ColorPickerFrame.info.swatchFunc()
end
function M.CancelColor()
	ColorPickerFrame:Hide()
	ColorPickerFrame.info.cancelFunc(ColorPickerFrame.previousValues)
end

-- In combat, for the soak and some scenarios.
function M.EnterCombat() M.combat = true end
function M.LeaveCombat() M.combat = false end

-- The older helpers (mock_base.lua): a thing in the world by its name alone.
function M.HoverWorld(text, anchorType)
	M.units.mouseover = nil
	M.worldUnit, M.worldObject = nil, nil
	M.worldData = text or "A creature"
	GameTooltip:SetWorldCursor(anchorType or Enum.WorldCursorAnchorType.Default)
end
function M.LeaveWorld()
	M.LeaveAll()
end

-- ---------------------------------------------------------------------------
-- Who is playing: the character's name and realm. M.character changes it for
-- the next Boot (logging in another character); nameUnknown, nameEmpty,
-- nameSecret and noRealm stand for a game that has not said yet.
-- ---------------------------------------------------------------------------

M.character = { name = "Testchar", realm = "Testrealm" }
function UnitName(token)
	assert(rawtype(token) == "string", "UnitName: a unit token")
	if token ~= "player" then return nil end
	local c = M.character
	if c.nameUnknown then return nil, nil end
	if c.nameEmpty then return "", nil end
	if c.nameSecret then return M.Secret(c.name), nil end
	return c.name, nil
end
function GetRealmName()
	if M.character.noRealm then return "" end
	return M.character.realm
end

-- ---------------------------------------------------------------------------
-- Kills: PARTY_KILL(attackerGUID, targetGUID) when you, your pet or your group
-- kill something (opts.secret: the game hides who died), and UNIT_LOOT(GUID,
-- hasLoot) when its corpse has loot for you (opts.noLoot: it has none; the
-- game then says nothing).
-- ---------------------------------------------------------------------------

M.playerGUID = "Player-4372-0ABCDEF0"
function M.Kill(guid, opts)
	opts = opts or {}
	if not opts.noPartyKill then
		local target = guid
		if opts.secret then target = M.Secret(guid) end
		M.Fire("PARTY_KILL", opts.secret and M.Secret(M.playerGUID) or M.playerGUID, target)
	end
	if not opts.noLoot then
		M.Fire("UNIT_LOOT", guid, true)
	end
end
-- The corpse is looted: its slots (items, and coins unless opts.noCoins), all
-- from this corpse; then the corpse is empty (UNIT_LOOT false).
function M.LootCorpse(guid, items, opts)
	opts = opts or {}
	local slots = {}
	if not opts.noCoins then slots[#slots + 1] = { money = true, source = guid } end
	for _, item in ipairs(items or {}) do
		slots[#slots + 1] = { id = item.id, name = item.name or ("Item " .. item.id), qty = item.qty or 1, quality = item.quality, source = guid }
	end
	M.Loot({ slots = slots }, opts.keepOpen)
	if not opts.keepOpen then M.Fire("UNIT_LOOT", guid, false) end
end
