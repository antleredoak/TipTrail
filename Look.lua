-- SPDX-License-Identifier: MIT
-- TipTrail
-- The look: the tooltip's background and border in your own colors and
-- opacity, or the game's own look; and the presets, which set the look and the
-- gatherer lines together.
--
-- The game colors a tooltip's background and border in
-- SharedTooltip_SetBackdropStyle: when the tooltip is made, each time it hides
-- (so it starts plain next time), and when something shows in a special style
-- (a few items have their own). That function is hooked with hooksecurefunc,
-- which runs after the game's own code: the plain style is then colored over
-- with yours. Special styles are left as the game has them. Turning your colors
-- off puts back the colors the game had just set.
--
-- Only colors are changed (SetCenterColor, SetBorderColor on the tooltip's
-- frame art): never its size, place, lines or owner.

local _, ns = ...

local Look = {}
ns.Look = Look

-- The tooltips colored: the game's tooltip, the item comparisons shown beside
-- it, and the tooltip of an item link clicked in chat.
local TOOLTIPS = { "GameTooltip", "ShoppingTooltip1", "ShoppingTooltip2", "ItemRefTooltip" }
Look.TOOLTIPS = TOOLTIPS

-- The presets: the look and the gatherer lines together. "default" is the
-- game's own look with nothing added; its colors are not touched (so turning
-- your own colors back on brings back the last ones you had).
local PRESETS = {
	default = { styled = false, gatherer = false },
	gatherer = { styled = true, gatherer = true, background = { 0.05, 0.08, 0.04, 0.92 }, border = { 0.56, 0.74, 0.36, 1 } },
	dark = { styled = true, gatherer = false, background = { 0.02, 0.02, 0.03, 0.92 }, border = { 0.4, 0.4, 0.42, 1 } },
	glass = { styled = true, gatherer = false, background = { 0, 0, 0, 0.55 }, border = { 1, 1, 1, 0.3 } },
}
Look.PRESETS = PRESETS

local hooked = false
local game = {} -- [tooltip] = { center = { r, g, b, a }, border = { r, g, b, a } }: the colors the game last set
local painted = {} -- [tooltip] = true while it has your colors
local special = {} -- [tooltip] = true while the game shows it in a special style (left alone)
local paints = 0 -- how many times colors were put on (for /trail debug)

local function SameColor(a, b)
	for i = 1, 4 do
		if math.abs(a[i] - b[i]) > 0.5 / 255 then
			return false
		end
	end
	return true
end

-- The preset these settings are (the first that matches), or "custom".
function Look.MatchPreset(s)
	for _, word in ipairs(ns.CHOICES.preset.words) do
		local preset = PRESETS[word]
		if preset and s.styled == preset.styled and s.gatherer == preset.gatherer
			and (not preset.styled or (SameColor(s.background, preset.background) and SameColor(s.border, preset.border))) then
			return word
		end
	end
	return "custom"
end

-- Puts a preset's values into the settings. False for "custom" or an unknown word.
function Look.ApplyPreset(s, word)
	local preset = PRESETS[word]
	if not preset then
		return false
	end
	s.styled, s.gatherer = preset.styled, preset.gatherer
	if preset.background then
		s.background = ns.CopyColor(preset.background)
		s.border = ns.CopyColor(preset.border)
	end
	return true
end

-- The tooltip's frame art (a nine-slice with a center and a border), or nil.
local function Slice(tooltip)
	local slice = type(tooltip) == "table" and tooltip.NineSlice
	if type(slice) == "table" and type(slice.SetCenterColor) == "function" and type(slice.SetBorderColor) == "function" then
		return slice
	end
	return nil
end

-- "Yes", or an answer the game hides: left alone (as in Follow.lua).
local function Forbidden(tooltip)
	local answer = ns.Call(tooltip.IsForbidden, tooltip)
	return ns.IsSecret(answer) or answer == true
end

local function ReadColor(slice, getter)
	local r, g, b, a = ns.Call(slice[getter], slice)
	r, g, b, a = ns.Plain(r), ns.Plain(g), ns.Plain(b), ns.Plain(a)
	if r and g and b then
		return { r, g, b, a or 1 }
	end
	return nil
end

local function Ours(tooltip)
	for _, name in ipairs(TOOLTIPS) do
		if tooltip ~= nil and _G[name] == tooltip then
			return true
		end
	end
	return false
end

local function Paint(tooltip, slice)
	local s = ns.settings
	local bg, border = s.background, s.border
	slice:SetCenterColor(bg[1], bg[2], bg[3], bg[4])
	slice:SetBorderColor(border[1], border[2], border[3], border[4])
	painted[tooltip] = true
	paints = paints + 1
end

-- Back to the colors the game had set (when known).
local function Unpaint(tooltip, slice)
	local saved = game[tooltip]
	if saved and saved.center then
		local c = saved.center
		slice:SetCenterColor(c[1], c[2], c[3], c[4])
	end
	if saved and saved.border then
		local c = saved.border
		slice:SetBorderColor(c[1], c[2], c[3], c[4])
	end
	painted[tooltip] = nil
end

-- Remembers the colors the game has just set on a tooltip (before yours go on).
local function Remember(tooltip, slice)
	game[tooltip] = { center = ReadColor(slice, "GetCenterColor"), border = ReadColor(slice, "GetBorderColor") }
end

-- After the game has styled a tooltip. style nil: its plain look.
local function OnBackdropStyle(tooltip, style, embedded)
	if not Ours(tooltip) or Forbidden(tooltip) then
		return
	end
	local slice = Slice(tooltip)
	if not slice then
		return
	end
	Remember(tooltip, slice)
	painted[tooltip] = nil
	special[tooltip] = style ~= nil or nil
	if ns.settings and ns.settings.styled and style == nil and not embedded and not tooltip.IsEmbedded then
		Paint(tooltip, slice)
	end
end

function Look.Init()
	if hooked then
		return
	end
	if type(SharedTooltip_SetBackdropStyle) == "function" then
		hooksecurefunc("SharedTooltip_SetBackdropStyle", function(tooltip, style, embedded)
			local ok, err = pcall(OnBackdropStyle, tooltip, style, embedded)
			if not ok then
				ns.ReportOnce("look", err)
			end
		end)
		hooked = true
	end
	Look.Refresh()
end

-- After a setting changed (and at start-up): every tooltip gets your colors
-- now, or the game's back; one in a special style keeps it until it hides.
function Look.Refresh()
	if not ns.settings then
		return
	end
	for _, name in ipairs(TOOLTIPS) do
		local tooltip = _G[name]
		local slice = tooltip and not Forbidden(tooltip) and Slice(tooltip)
		if slice and not tooltip.IsEmbedded and not special[tooltip] then
			if ns.settings.styled then
				if not painted[tooltip] then
					Remember(tooltip, slice)
				end
				Paint(tooltip, slice)
			elseif painted[tooltip] then
				Unpaint(tooltip, slice)
			end
		end
	end
end

function Look.IsPainted(tooltip)
	return painted[tooltip] == true
end

function Look.IsHooked()
	return hooked
end

function Look.DebugLine()
	local n, found = 0, 0
	for _, name in ipairs(TOOLTIPS) do
		local tooltip = _G[name]
		if tooltip then
			found = found + 1
			if painted[tooltip] then
				n = n + 1
			end
		end
	end
	local s = ns.settings
	return string.format("preset %s, own colors %s, %d of %d tooltips colored now (%d of %d found), style hook %s, colored %d times.",
		s.preset, s.styled and "on" or "off", n, #TOOLTIPS, found, #TOOLTIPS, hooked and "on" or "MISSING", paints)
end
