-- SPDX-License-Identifier: MIT
-- A small stand-in for the WoW Forever client, enough to run an addon offline.
-- Frames keep their anchors, sizes, scripts and shown state; GameTooltip keeps
-- its owner, anchor type and lines. Nothing is drawn. A method the stand-in
-- does not have raises, so a typo in the addon shows up as an error.
--
-- Set up by run.py, which passes in:
--   REAL_SET_DEFAULT_ANCHOR  the text of GameTooltip_SetDefaultAnchor from the
--                            Forever UI source (Blizzard_SharedXML/SharedTooltipTemplates.lua)
--   TOC_VERSION              the addon's version from its .toc

M = {}
local rawtype = type

-- ---------------------------------------------------------------------------
-- Bookkeeping
-- ---------------------------------------------------------------------------

M.chat = {}
M.errors = {} -- reached the error handler
M.timers = {}
M.now = 0
M.frames = {} -- every frame, in creation order
M.cursorX, M.cursorY = 960, 540 -- screen pixels, from the bottom left
M.uiScale = 1
M.combat = false
M.editMode = false
M.screenW, M.screenH = 1920, 1080
M.tipW, M.tipH = 200, 80
M.secretSize = false -- GameTooltip's GetWidth / GetHeight return secret values
M.secretAnchor = false -- GameTooltip:IsAnchoringSecret() says true
M.globalsRead = {}
M.globalsWritten = {}
M.methodsCalled = {} -- ["Type:Method"] = true for every widget method the addon touched

function print(...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[#parts + 1] = tostring((select(i, ...)))
	end
	M.chat[#M.chat + 1] = table.concat(parts, " ")
end

local function handler(err)
	M.errors[#M.errors + 1] = tostring(err)
end
function geterrorhandler()
	return handler
end

-- ---------------------------------------------------------------------------
-- Secret values: arithmetic and comparison on them raise, as in the game.
-- ---------------------------------------------------------------------------

local secretMeta = {}
local function secretError()
	error("attempt to perform arithmetic on a secret number value (execution tainted by an addon)", 2)
end
secretMeta.__add, secretMeta.__sub, secretMeta.__mul, secretMeta.__div = secretError, secretError, secretError, secretError
secretMeta.__unm, secretMeta.__lt, secretMeta.__le, secretMeta.__pow, secretMeta.__mod = secretError, secretError, secretError, secretError, secretError
secretMeta.__eq = secretError
secretMeta.__concat = function()
	return M.Secret(0)
end
secretMeta.__tostring = function()
	return "<secret>"
end

function M.Secret(value)
	return setmetatable({ secretValue = value }, secretMeta)
end
function M.IsSecret(value)
	return rawtype(value) == "table" and getmetatable(value) == secretMeta
end
function issecretvalue(value)
	return M.IsSecret(value)
end
-- type() of a secret number is "number" in the game.
function type(value)
	if M.IsSecret(value) then
		return "number"
	end
	return rawtype(value)
end
local function Num(value) -- for the mock's own sums
	if M.IsSecret(value) then
		return value.secretValue
	end
	return value
end

-- ---------------------------------------------------------------------------
-- Widgets
-- ---------------------------------------------------------------------------

local Region = {}
local classes = {}

local function Class(name, ...)
	local class = { __type = name, __is = { [name] = true } }
	local parents = { ... }
	for _, parent in ipairs(parents) do
		for k, v in pairs(parent) do
			if k == "__is" then
				for t in pairs(v) do
					class.__is[t] = true
				end
			elseif k ~= "__type" and class[k] == nil then
				class[k] = v
			end
		end
	end
	classes[name] = class
	class.__index = function(self, key)
		local method = class[key]
		if method ~= nil and rawtype(method) == "function" then
			M.methodsCalled[name .. ":" .. key] = true
		end
		return method
	end
	return class
end

-- Shared by textures, font strings and frames.
function Region:GetName() return self.name end
function Region:GetObjectType() return getmetatable(self).__type end
function Region:IsObjectType(t) return getmetatable(self).__is[t] == true end
function Region:IsForbidden() return self.forbidden == true end
function Region:GetParent() return self.parent end
function Region:SetParent(parent) self.parent = parent end
function Region:SetSize(w, h) self.width, self.height = w, h end
function Region:SetWidth(w) self.width = w end
function Region:SetHeight(h) self.height = h end
function Region:GetWidth() return self.width or 0 end
function Region:GetHeight() return self.height or 0 end
function Region:GetSize() return self:GetWidth(), self:GetHeight() end
function Region:SetPoint(point, relativeTo, relativePoint, x, y)
	assert(rawtype(point) == "string", "SetPoint: point must be a string")
	if rawtype(relativeTo) == "number" then -- SetPoint(point, x, y)
		relativeTo, relativePoint, x, y = self.parent, point, relativeTo, relativePoint
	elseif rawtype(relativeTo) == "string" then
		relativeTo = _G[relativeTo]
	end
	relativeTo = relativeTo or self.parent
	relativePoint = relativePoint or point
	x, y = x or 0, y or 0
	assert(not M.IsSecret(x) and not M.IsSecret(y), "SetPoint: secret offset")
	assert(rawtype(x) == "number" and rawtype(y) == "number", "SetPoint: offsets must be numbers")
	assert(x == x and y == y, "SetPoint: NaN offset")
	self.points = self.points or {}
	for i, p in ipairs(self.points) do
		if p[1] == point then
			table.remove(self.points, i)
			break
		end
	end
	table.insert(self.points, { point, relativeTo, relativePoint, x, y })
	self.setPointCount = (self.setPointCount or 0) + 1
end
function Region:SetAllPoints(relativeTo)
	self.points = { { "TOPLEFT", relativeTo or self.parent, "TOPLEFT", 0, 0 }, { "BOTTOMRIGHT", relativeTo or self.parent, "BOTTOMRIGHT", 0, 0 } }
end
function Region:ClearAllPoints() self.points = {} end
function Region:GetNumPoints() return #(self.points or {}) end
function Region:GetPoint(i)
	local p = (self.points or {})[i or 1]
	if p then
		return p[1], p[2], p[3], p[4], p[5]
	end
end
function Region:Show() self.shown = true end
function Region:Hide() self.shown = false end
function Region:SetShown(shown) if shown then self:Show() else self:Hide() end end
function Region:IsShown() return self.shown ~= false end
function Region:IsVisible()
	if self.shown == false then return false end
	if self.parent then return self.parent:IsVisible() end
	return true
end
function Region:SetAlpha(a) self.alpha = a end
function Region:GetAlpha() return self.alpha or 1 end
function Region:SetScale(s) self.scale = s end
function Region:GetScale() return self.scale or 1 end
function Region:GetEffectiveScale()
	local s = self.scale or 1
	if self == UIParent then return M.uiScale * s end
	if self.parent then return self.parent:GetEffectiveScale() * s end
	return s
end

local Texture = Class("Texture", Region)
function Texture:SetTexture(t) self.texture = t; self.color = nil; return true end
function Texture:SetColorTexture(r, g, b, a) self.color = { r, g, b, a }; self.texture = nil end
function Texture:SetTexCoord(...) self.texCoord = { ... } end
function Texture:SetDesaturated(d) self.desaturated = d and true or false end
function Texture:IsDesaturated() return self.desaturated == true end
function Texture:SetAtlas(a) self.atlas = a end
function Texture:SetVertexColor(...) self.vertexColor = { ... } end
function Texture:SetBlendMode(m) self.blend = m end
function Texture:SetDrawLayer(l) self.layer = l end

-- A mask: SetTexture(path, wrapH, wrapV); a texture shows only where its masks are.
local MaskTexture = Class("MaskTexture", Region)
function MaskTexture:SetTexture(t, wrapH, wrapV) self.texture = t; self.wrap = { wrapH, wrapV }; return true end
function Texture:AddMaskTexture(mask)
	assert(getmetatable(mask) == MaskTexture, "AddMaskTexture: not a mask texture")
	self.masks = self.masks or {}
	self.masks[#self.masks + 1] = mask
end
function Texture:GetNumMaskTextures() return #(self.masks or {}) end

local FontString = Class("FontString", Region)
function FontString:SetText(t) self.text = t ~= nil and tostring(t) or nil end
function FontString:GetText() return self.text end
function FontString:SetFontObject(f) self.font = f end
function FontString:SetJustifyH(j) self.justifyH = j end
function FontString:SetJustifyV(j) self.justifyV = j end
function FontString:SetWordWrap(w) self.wrap = w end
function FontString:SetTextColor(...) self.textColor = { ... } end
function FontString:SetFormattedText(fmt, ...) self.text = string.format(fmt, ...) end

local Frame = Class("Frame", Region)
function Frame:SetScript(event, fn)
	self.scripts = self.scripts or {}
	self.scripts[event] = fn
end
function Frame:GetScript(event) return self.scripts and self.scripts[event] end
function Frame:HookScript(event, fn)
	local old = self:GetScript(event)
	self:SetScript(event, function(...)
		if old then old(...) end
		fn(...)
	end)
end
function Frame:HasScript(event) return true end
function Frame:RegisterEvent(event)
	assert(rawtype(event) == "string")
	self.events = self.events or {}
	self.events[event] = true
end
function Frame:UnregisterEvent(event) if self.events then self.events[event] = nil end end
function Frame:UnregisterAllEvents() self.events = {} end
function Frame:Show()
	local was = self.shown ~= false
	self.shown = true
	if not was and self.scripts and self.scripts.OnShow then self.scripts.OnShow(self) end
end
function Frame:Hide()
	local was = self.shown ~= false
	self.shown = false
	if was and self.scripts and self.scripts.OnHide then self.scripts.OnHide(self) end
end
function Frame:SetShown(shown) if shown then self:Show() else self:Hide() end end
function Frame:CreateTexture(name, layer)
	local t = setmetatable({ parent = self, name = name, layer = layer }, Texture)
	if name then _G[name] = t end
	return t
end
function Frame:CreateMaskTexture(name, layer)
	local m = setmetatable({ parent = self, name = name, layer = layer }, MaskTexture)
	if name then _G[name] = m end
	return m
end
function Frame:CreateFontString(name, layer, template)
	local f = setmetatable({ parent = self, name = name, layer = layer, font = template }, FontString)
	if name then _G[name] = f end
	return f
end
function Frame:SetFrameStrata(s) self.strata = s end
function Frame:GetFrameStrata() return self.strata or "MEDIUM" end
function Frame:SetFrameLevel(l) self.level = l end
function Frame:GetFrameLevel() return self.level or 0 end
function Frame:SetFixedFrameStrata(v) end
function Frame:SetFixedFrameLevel(v) end
function Frame:EnableMouse(v) self.mouse = v end
function Frame:EnableMouseMotion(v) self.mouseMotion = v end
function Frame:IsMouseEnabled() return self.mouse == true end
function Frame:SetMovable(v) self.movable = v end
function Frame:SetClampedToScreen(v) self.clamped = v end
function Frame:IsClampedToScreen() return self.clamped == true end
function Frame:RegisterForDrag(...) self.dragButtons = { ... } end
function Frame:StartMoving()
	assert(self.movable, "StartMoving: the frame is not movable")
	self.moving = true
end
function Frame:StopMovingOrSizing() self.moving = false; self.sizing = nil end
function Frame:SetResizable(v) self.resizable = v and true or false end
function Frame:IsResizable() return self.resizable == true end
function Frame:SetResizeBounds(minW, minH, maxW, maxH)
	-- M.noResizeBounds: a client without it (calling it fails, as a nil method would).
	if M.noResizeBounds then error("attempt to call method 'SetResizeBounds' (a nil value)") end
	assert(rawtype(minW) == "number" and rawtype(minH) == "number", "SetResizeBounds: numbers")
	self.bounds = { minW, minH, maxW, maxH }
end
function Frame:GetResizeBounds()
	local b = self.bounds or { 0, 0, 0, 0 }
	return b[1], b[2], b[3], b[4]
end
function Frame:StartSizing(point)
	-- The real client refuses to size a frame that is not resizable.
	assert(self.resizable, "StartSizing: the frame is not resizable")
	self.sizing = point or "BOTTOMRIGHT"
end
-- A frame's size: OnSizeChanged runs when it changes.
local function Resized(self, w, h)
	local changed = w ~= self.width or h ~= self.height
	self.width, self.height = w, h
	local fn = changed and self.scripts and self.scripts.OnSizeChanged
	if fn then fn(self, w or 0, h or 0) end
end
function Frame:SetSize(w, h) Resized(self, w, h) end
function Frame:SetWidth(w) Resized(self, w, self.height) end
function Frame:SetHeight(h) Resized(self, self.width, h) end
function Frame:SetToplevel(v) self.toplevel = v end
function Frame:IsAnchoringSecret() return false end
function Frame:GetCenter()
	return (self.cx or 0), (self.cy or 0)
end
function Frame:SetID(id) self.id = id end
function Frame:GetID() return self.id or 0 end
function Frame:Raise() end

local Button = Class("Button", Frame)
function Button:RegisterForClicks(...) self.clickButtons = { ... } end
function Button:SetHighlightTexture(t) self.highlight = t end
function Button:SetNormalTexture(t) self.normal = t end
function Button:SetPushedTexture(t) self.pushed = t end
function Button:SetHighlightAtlas(a) self.highlight = a end
function Button:LockHighlight() self.highlightLocked = true end
function Button:UnlockHighlight() self.highlightLocked = false end
function Button:SetEnabled(v) self.enabled = v and true or false end
function Button:IsEnabled() return self.enabled ~= false end
function Button:Enable() self.enabled = true end
function Button:Disable() self.enabled = false end
function Button:Click(mouseButton)
	if self.enabled == false then return end
	if self.scripts and self.scripts.OnClick then
		self.scripts.OnClick(self, mouseButton or "LeftButton", false)
	end
end
function Button:SetText(t) self.label = t end
function Button:GetText() return self.label end

local CheckButton = Class("CheckButton", Button)
function CheckButton:SetChecked(v) self.checked = v and true or false end
function CheckButton:GetChecked() return self.checked == true end
function CheckButton:Click(mouseButton)
	if self.enabled == false then return end
	self.checked = not self.checked -- the game ticks or unticks before OnClick
	if self.scripts and self.scripts.OnClick then
		self.scripts.OnClick(self, mouseButton or "LeftButton", false)
	end
end

local Slider = Class("Slider", Frame)
function Slider:SetMinMaxValues(lo, hi) self.min, self.max = lo, hi end
function Slider:GetMinMaxValues() return self.min, self.max end
function Slider:SetValueStep(s) self.step = s end
function Slider:SetObeyStepOnDrag(v) self.obey = v end
function Slider:GetValue() return self.value or self.min or 0 end
function Slider:SetValue(v)
	v = math.max(self.min or v, math.min(self.max or v, v))
	local changed = v ~= self.value
	self.value = v
	if changed and self.scripts and self.scripts.OnValueChanged then
		self.scripts.OnValueChanged(self, v, false)
	end
end
function Slider:SetEnabled(v) self.enabled = v end

-- GameTooltip: owner, anchor type and lines; Show / Hide as frames.
local Tooltip = Class("GameTooltip", Frame)
function Tooltip:SetOwner(owner, anchor, x, y)
	assert(owner ~= nil, "SetOwner: no owner")
	self.owner = owner
	self.anchorType = anchor or "ANCHOR_LEFT"
	if self.anchorType ~= "ANCHOR_PRESERVE" then -- ANCHOR_PRESERVE keeps the anchors it had
		self.points = {}
	end
	self.lines = {}
	self.setOwnerCount = (self.setOwnerCount or 0) + 1
end
function Tooltip:GetOwner() return self.owner end
function Tooltip:IsOwned(frame) return self.owner == frame end
function Tooltip:GetAnchorType() return self.anchorType end
function Tooltip:SetText(text, ...) self.lines = { tostring(text) } end
function Tooltip:AddLine(text, ...) self.lines = self.lines or {}; self.lines[#self.lines + 1] = tostring(text) end
function Tooltip:AddDoubleLine(a, b) self:AddLine(tostring(a) .. " " .. tostring(b)) end
function Tooltip:ClearLines() self.lines = {} end
function Tooltip:NumLines() return #(self.lines or {}) end
function Tooltip:FadeOut() self.fading = true end
function Tooltip:IsAnchoringSecret()
	if self == GameTooltip and M.secretObjectSecrets then return M.Secret(false) end
	return self == GameTooltip and M.secretAnchor
end
-- Getters the game returns as secret values when that part of the frame is secret.
function Tooltip:IsShown()
	if self == GameTooltip and M.secretShown then return M.Secret(self.shown ~= false) end
	return self.shown ~= false
end
function Tooltip:IsForbidden()
	if self == GameTooltip and M.secretSecurity then return M.Secret(false) end
	return self.forbidden == true
end
function Tooltip:IsObjectType(t)
	if self == GameTooltip and M.secretType then return M.Secret(true) end
	return getmetatable(self).__is[t] == true
end
function Tooltip:GetEffectiveScale()
	local s = Region.GetEffectiveScale(self)
	if self == GameTooltip and M.secretScale then return M.Secret(s) end
	return s
end
function Tooltip:GetWidth()
	if self == GameTooltip and M.secretSize then return M.Secret(M.tipW) end
	return self.width or M.tipW
end
function Tooltip:GetHeight()
	if self == GameTooltip and M.secretSize then return M.Secret(M.tipH) end
	return self.height or M.tipH
end
function Tooltip:Hide()
	local was = self.shown ~= false
	self.shown = false
	if was then
		-- The owner is kept (the worst case for the addon: it must notice the hide itself).
		self.fading = false
		if self.scripts and self.scripts.OnHide then self.scripts.OnHide(self) end
	end
end

local Minimal = Class("Minimal", Frame) -- forbidden or odd frames

function CreateFrame(kind, name, parent, template)
	local class = classes[kind == "Frame" and "Frame" or kind]
	assert(class, "CreateFrame: unknown frame type " .. tostring(kind))
	local frame = setmetatable({ name = name, parent = parent, template = template, shown = true }, class)
	M.frames[#M.frames + 1] = frame
	if name then
		_G[name] = frame
	end
	if template then
		for t in string.gmatch(template, "[^,%s]+") do
			M.ApplyTemplate(frame, t)
		end
	end
	return frame
end

-- The few templates the addon uses, with the keys the real ones have.
local templates = {}
function M.ApplyTemplate(frame, name)
	local fn = templates[name]
	assert(fn, "CreateFrame: template not in the mock: " .. name)
	fn(frame)
end
templates.DefaultPanelTemplate = function(f)
	f.TitleContainer = { TitleText = f:CreateFontString(nil, "OVERLAY") }
	f.SetTitle = function(self, text) self.TitleContainer.TitleText:SetText(text) end
end
templates.UIPanelCloseButtonDefaultAnchors = function(f) f:SetPoint("TOPRIGHT", f.parent, "TOPRIGHT", 0, 0) end
templates.UICheckButtonTemplate = function(f) f.Text = f:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall") end
templates.UIRadioButtonTemplate = function(f) f.text = f:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall") end
templates.UISliderTemplateWithLabels = function(f)
	f.Text = f:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	f.Low = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	f.High = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
end

-- ---------------------------------------------------------------------------
-- The game's frames and functions
-- ---------------------------------------------------------------------------

UIParent = CreateFrame("Frame", "UIParent")
function classes.Frame.GetWidth(self)
	if self == UIParent then return M.screenW / M.uiScale end
	return self.width or 0
end
function classes.Frame.GetHeight(self)
	if self == UIParent then return M.screenH / M.uiScale end
	return self.height or 0
end
for _, class in pairs(classes) do
	if class ~= classes.Frame and class.__is.Frame and class ~= classes.GameTooltip then
		class.GetWidth, class.GetHeight = classes.Frame.GetWidth, classes.Frame.GetHeight
	end
end
WorldFrame = CreateFrame("Frame", "WorldFrame")
Minimap = CreateFrame("Frame", "Minimap", UIParent)
Minimap:SetSize(140, 140)
Minimap.cx, Minimap.cy = 1800, 960
MinimapBackdrop = CreateFrame("Frame", "MinimapBackdrop", Minimap)
GameTooltipDefaultContainer = CreateFrame("Frame", "GameTooltipDefaultContainer", UIParent)
GameTooltipDefaultContainer:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -100, 120)
GameTooltipDefaultContainer:Hide()
SharedTooltipDefaultContainer = CreateFrame("Frame", "SharedTooltipDefaultContainer", UIParent)
SharedTooltipDefaultContainer:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -100, 120)
GameTooltip = CreateFrame("GameTooltip", "GameTooltip", UIParent)
GameTooltip:Hide()
GameTooltip:SetClampedToScreen(true)
EmbeddedItemTooltip = CreateFrame("GameTooltip", "EmbeddedItemTooltip", UIParent)
EmbeddedItemTooltip:Hide()
QueueStatusFrame = CreateFrame("Frame", "QueueStatusFrame", UIParent)
EditModeManagerFrame = CreateFrame("Frame", "EditModeManagerFrame", UIParent)
EditModeManagerFrame.IsEditModeActive = function() return M.editMode end

Enum = { WorldCursorAnchorType = { None = 0, Default = 1, Cursor = 2, Nameplate = 3 } }
SOUNDKIT = { IG_MAINMENU_OPTION_CHECKBOX_ON = 856 }
function PlaySound(id) M.lastSound = id end
UISpecialFrames = {}
SlashCmdList = {}
tinsert = table.insert
function strtrim(s) return (string.gsub(s or "", "^%s*(.-)%s*$", "%1")) end
function time() return 1796000000 + math.floor(M.now) end
function GetTime() return M.now end
function GetCursorPosition() return M.cursorX, M.cursorY end
function InCombatLockdown() return M.combat end
C_AddOns = { GetAddOnMetadata = function(name, key) if key == "Version" then return TOC_VERSION end end }
C_Timer = { After = function(seconds, fn)
	assert(rawtype(seconds) == "number" and rawtype(fn) == "function", "C_Timer.After: bad arguments")
	M.timers[#M.timers + 1] = { at = M.now + seconds, fn = fn }
end }

-- hooksecurefunc: the original runs, then the hook; an error in the hook goes to
-- the error handler and does not reach the caller.
function hooksecurefunc(a, b, c)
	local tbl, key, hook
	if rawtype(a) == "string" then
		tbl, key, hook = _G, a, b
	else
		tbl, key, hook = a, b, c
	end
	local original = tbl[key]
	assert(rawtype(original) == "function", "hooksecurefunc: no function " .. tostring(key))
	M.hooks = (M.hooks or 0) + 1
	rawset(tbl, key, function(...)
		local r = { original(...) }
		local ok, err = pcall(hook, ...)
		if not ok then handler(err) end
		return unpack(r)
	end)
end

-- The game's own code, from the Forever UI source.
assert(loadstring(REAL_SET_DEFAULT_ANCHOR, "@SharedTooltipTemplates.lua"))()

-- GameTooltipDataMixin:SetWorldCursor (Blizzard_GameTooltip/Mainline/GameTooltip.lua),
-- shortened: the anchoring is the same; the tooltip data is a line of text.
-- An instance field, as mixin methods are in the game.
rawset(GameTooltip, "SetWorldCursor", function(self, anchorType, parent)
	local data = M.worldData
	parent = parent or UIParent
	if anchorType == Enum.WorldCursorAnchorType.Default then
		GameTooltip_SetDefaultAnchor(self, parent)
	elseif anchorType == Enum.WorldCursorAnchorType.Cursor then
		self:SetOwner(UIParent, "ANCHOR_CURSOR")
	elseif anchorType == Enum.WorldCursorAnchorType.Nameplate then
		self:SetOwner(parent, "ANCHOR_NONE")
		self:SetPoint("BOTTOM", M.nameplate or UIParent, "TOP", 0, 10)
	end
	if data then
		self:ClearLines()
		self:AddLine(data)
		self:Show()
	elseif self:IsShown() then
		self:FadeOut()
	end
end)

-- ---------------------------------------------------------------------------
-- Driving the client
-- ---------------------------------------------------------------------------

function M.Fire(event, ...)
	for _, frame in ipairs(M.frames) do
		if frame.events and frame.events[event] and frame.scripts and frame.scripts.OnEvent then
			frame.scripts.OnEvent(frame, event, ...)
		end
	end
end

-- One frame: due timers, then every visible frame's OnUpdate.
function M.Frame(elapsed)
	elapsed = elapsed or 0.016
	M.now = M.now + elapsed
	local due = {}
	for i = #M.timers, 1, -1 do
		if M.timers[i].at <= M.now then
			table.insert(due, 1, table.remove(M.timers, i))
		end
	end
	for _, timer in ipairs(due) do
		timer.fn()
	end
	for _, frame in ipairs(M.frames) do
		local fn = frame.scripts and frame.scripts.OnUpdate
		if fn and frame:IsVisible() then
			fn(frame, elapsed)
		end
	end
end

function M.Run(seconds, step)
	step = step or 0.05
	local t = 0
	while t < seconds - 1e-9 do
		M.Frame(step)
		t = t + step
	end
end

function M.MoveCursor(x, y)
	M.cursorX, M.cursorY = x, y
end

-- The mouse goes over a frame whose OnEnter shows its tooltip in the corner (a unit frame, say).
function M.HoverUI(owner, text)
	GameTooltip_SetDefaultAnchor(GameTooltip, owner)
	GameTooltip:SetText(text or "A unit frame")
	GameTooltip:Show()
end

-- The mouse goes over something in the world: what WORLD_CURSOR_TOOLTIP_UPDATE does.
function M.HoverWorld(text, anchorType)
	M.worldData = text or "A creature"
	GameTooltip:SetWorldCursor(anchorType or Enum.WorldCursorAnchorType.Default)
end
function M.LeaveWorld()
	M.worldData = nil
	GameTooltip:SetWorldCursor(Enum.WorldCursorAnchorType.None)
end

-- Loads the addon's files (with its own environment, to record the globals it uses)
-- and runs the start-up events.
function M.LoadAddon(name, files, ns)
	ns = ns or {}
	local env = setmetatable({}, {
		__index = function(_, key)
			M.globalsRead[key] = true
			return _G[key]
		end,
		__newindex = function(_, key, value)
			M.globalsWritten[key] = true
			_G[key] = value
		end,
	})
	for _, file in ipairs(files) do
		local chunk = assert(loadstring(file.text, "@" .. name .. "/" .. file.name))
		setfenv(chunk, env)
		chunk(name, ns)
	end
	M.ns = ns
	return ns
end

function M.Start(name)
	M.Fire("ADDON_LOADED", name)
	M.Fire("PLAYER_LOGIN")
	M.Fire("PLAYER_ENTERING_WORLD", true, false)
end
