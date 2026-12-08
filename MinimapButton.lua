-- SPDX-License-Identifier: MIT
-- MinimapButton: a round button on the edge of the minimap.
--
-- Looks like the minimap buttons other addons make (the game's tracking-button
-- border and background, at the sizes the game's art is drawn for), so button
-- collectors such as Minimap Bundle can gather it, without needing a library.
-- Each addon loads its own copy of this file into its own namespace.
--
--   local button = ns.MinimapButton.Create({
--       name = "MyAddonMinimapButton",  -- global frame name
--       label = "My Addon",             -- shown by button collectors
--       icon = 134400,                  -- texture file ID or path
--       settings = savedTable,          -- .angle (degrees) and .hide are kept here
--       defaultAngle = 225,
--       onClick = function(mouseButton) end,
--       onTooltip = function(tooltip) end,    -- fill in GameTooltip
--       -- optional:
--       draw = function(button, modern) end,  -- own artwork instead of an icon
--       onEnter = function(button) end,       -- replaces the tooltip handling
--       onLeave = function(button) end,
--   })

local _, ns = ...

local MinimapButton = {}
ns.MinimapButton = MinimapButton

local BORDER_TEXTURE = 136430 -- Interface\Minimap\MiniMap-TrackingBorder
local BACKGROUND_TEXTURE = 136467 -- Interface\Minimap\UI-Minimap-Background
local HIGHLIGHT_TEXTURE = 136477 -- Interface\Minimap\UI-Minimap-ZoomButton-Highlight
local EDGE_OFFSET = 5 -- how far outside the minimap's edge the button's centre sits
local CORNER_TUCK = 10 -- on a square corner, how far the button is pulled in from the very corner

local OPPOSITE = { TOPLEFT = "BOTTOMRIGHT", TOPRIGHT = "BOTTOMLEFT", BOTTOMLEFT = "TOPRIGHT", BOTTOMRIGHT = "TOPLEFT" }

-- Runs a callback; a failure is logged and handed to the game's error handler.
local function Run(fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		if ns.LogError then
			pcall(ns.LogError, "minimap button", err)
		end
		local handler = geterrorhandler and geterrorhandler()
		if handler then
			pcall(handler, err)
		end
	end
end

-- Addons that reshape the minimap say how through a global GetMinimapShape(),
-- which returns "ROUND", "SQUARE", "CORNER-<corner>" (only that corner round),
-- "SIDE-<side>" (the two corners on that side round) or "TRICORNER-<corner>"
-- (all but the opposite corner round). Whether one corner ("TOPLEFT" and so on)
-- of the minimap is round:
function MinimapButton.CornerIsRound(shape, corner)
	if type(shape) ~= "string" or shape == "ROUND" then
		return true
	elseif shape == "SQUARE" then
		return false
	end
	local kind, where = string.match(shape, "^(%u+)%-(%u+)$")
	if kind == "CORNER" then
		return corner == where
	elseif kind == "SIDE" then
		return string.find(corner, where, 1, true) ~= nil
	elseif kind == "TRICORNER" then
		return corner ~= OPPOSITE[where]
	end
	return true -- a shape this file does not know: treat it as round
end

-- Where on the minimap's edge a button at `degrees` sits: x, y from its middle.
-- Round edge: on the circle (an ellipse for a stretched minimap). Square
-- corner: straight out along the angle to the square's side, the very corner
-- tucked in a little.
function MinimapButton.Offset(degrees, halfWidth, halfHeight, shape)
	local angle = math.rad(degrees)
	local dx, dy = math.cos(angle), math.sin(angle)
	local corner = (dy > 0 and "TOP" or "BOTTOM") .. (dx < 0 and "LEFT" or "RIGHT")
	if MinimapButton.CornerIsRound(shape, corner) then
		return dx * halfWidth, dy * halfHeight
	end
	local toSide = 1 / math.max(math.abs(dx), math.abs(dy))
	local x, y = dx * toSide * halfWidth, dy * toSide * halfHeight
	local length = math.sqrt(x * x + y * y)
	local most = math.sqrt(halfWidth * halfWidth + halfHeight * halfHeight) - CORNER_TUCK
	if length > most then
		x, y = x * most / length, y * most / length
	end
	return x, y
end

-- Puts the button at its saved angle on the minimap's edge. Does nothing while
-- another addon (a button collector) has taken the button off the minimap.
function MinimapButton.Place(button)
	if button:GetParent() ~= Minimap then
		return
	end
	local degrees = tonumber(button.settings.angle) or button.defaultAngle
	if degrees ~= degrees or degrees == math.huge or degrees == -math.huge then
		degrees = button.defaultAngle
	end
	local shape = _G.GetMinimapShape and _G.GetMinimapShape() or "ROUND"
	local x, y = MinimapButton.Offset(degrees, Minimap:GetWidth() / 2 + EDGE_OFFSET, Minimap:GetHeight() / 2 + EDGE_OFFSET, shape)
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

-- Shows or hides the button and remembers the choice.
function MinimapButton.SetShown(button, shown)
	button.settings.hide = not shown
	button:SetShown(shown and true or false)
	if shown then
		MinimapButton.Place(button)
	end
end

-- While dragging: the angle from the minimap's middle to the cursor.
local function OnDragUpdate(self)
	local centerX, centerY = Minimap:GetCenter()
	local cursorX, cursorY = GetCursorPosition()
	local scale = Minimap:GetEffectiveScale()
	if not centerX or not cursorX or not scale or scale == 0 then
		return
	end
	cursorX, cursorY = cursorX / scale, cursorY / scale
	self.settings.angle = math.deg(math.atan2(cursorY - centerY, cursorX - centerX)) % 360
	MinimapButton.Place(self)
end

function MinimapButton.Create(options)
	local settings = options.settings
	local button = CreateFrame("Button", options.name, Minimap)
	button.settings = settings
	button.defaultAngle = options.defaultAngle or 225
	button.displayName = options.label
	button:SetSize(31, 31)
	button:SetFrameStrata("MEDIUM")
	button:SetFrameLevel(8)
	button:RegisterForClicks("AnyUp")
	button:RegisterForDrag("LeftButton")
	button:SetHighlightTexture(HIGHLIGHT_TEXTURE)

	-- The border art is drawn at another size on clients with the newer minimap,
	-- which are the ones that have the addon compartment button.
	local modern = _G.AddonCompartmentFrame ~= nil

	local background = button:CreateTexture(nil, "BACKGROUND")
	background:SetTexture(BACKGROUND_TEXTURE)
	local border = button:CreateTexture(nil, "OVERLAY")
	border:SetTexture(BORDER_TEXTURE)
	border:SetPoint("TOPLEFT", button, "TOPLEFT", 0, 0)
	if modern then
		border:SetSize(50, 50)
		background:SetSize(24, 24)
		background:SetPoint("CENTER", button, "CENTER", 0, 0)
	else
		border:SetSize(53, 53)
		background:SetSize(20, 20)
		background:SetPoint("TOPLEFT", button, "TOPLEFT", 7, -5)
	end
	button.background = background
	button.border = border

	if options.draw then
		options.draw(button, modern)
	else
		local icon = button:CreateTexture(nil, "ARTWORK")
		icon:SetTexture(options.icon)
		icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
		if modern then
			icon:SetSize(18, 18)
			icon:SetPoint("CENTER", button, "CENTER", 0, 0)
		else
			icon:SetSize(17, 17)
			icon:SetPoint("TOPLEFT", button, "TOPLEFT", 7, -6)
		end
		button.icon = icon
	end

	button:SetScript("OnClick", function(_, mouseButton)
		if options.onClick then
			Run(options.onClick, mouseButton)
		end
	end)
	button:SetScript("OnEnter", function(self)
		if self.dragging then
			return
		end
		if options.onEnter then
			Run(options.onEnter, self)
		elseif options.onTooltip then
			GameTooltip:SetOwner(self, "ANCHOR_LEFT")
			Run(options.onTooltip, GameTooltip)
			GameTooltip:Show()
		end
	end)
	button:SetScript("OnLeave", function(self)
		if options.onLeave then
			Run(options.onLeave, self)
		else
			GameTooltip:Hide()
		end
	end)
	button:SetScript("OnDragStart", function(self)
		self.dragging = true
		self:LockHighlight()
		GameTooltip:Hide()
		if options.onDragStart then
			Run(options.onDragStart, self)
		end
		self:SetScript("OnUpdate", OnDragUpdate)
	end)
	button:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil)
		self:UnlockHighlight()
		self.dragging = false
	end)

	MinimapButton.Place(button)
	button:SetShown(not settings.hide)
	return button
end
