-- SPDX-License-Identifier: MIT
-- TipTrail
-- The settings window, in the game's own style: a portrait frame with the icon
-- in its corner, tabs hanging below it, and rows like the game's Settings
-- panel: the name on the left, its control on the right, a tooltip on hover.
-- Open it by clicking the minimap button or with /trail.
--
--   above the tabs  the switch: "Following: ON" or "OFF" (as the minimap
--                   button's right-click); "Settings for": all characters, or
--                   this character only; and the version
--   Following       how it follows (stick, glide, stay), where it sits (a 3 x 3
--                   picker round the cursor, flipping at the screen's edges,
--                   the distance), which tooltips, in combat, the minimap button
--   Look            the preset, and your own colors: background and border,
--                   each with its opacity
--   Loot            the kill lines and the gatherer lines, learning from your
--                   loot and whose numbers they show, what has been learned so
--                   far, and Forget
--   the bottom bar  what it does now, and a box to point at to try it
--
-- It is built from the game's newer templates (portrait frame, tab system,
-- minimal tick boxes and sliders, dropdown menus) where this client has them,
-- and from the older ones where it does not, so it always opens.

local _, ns = ...

local Options = {}
ns.Options = Options

local WIDTH, HEIGHT = 540, 500 -- (470 before 1.1.0; taller for the kill lines' rows)
local INSET_TOP, INSET_BOTTOM = 60, 26 -- the inset's place in the window (ButtonFrameTemplate)
-- The icon in the window's portrait: left, right, top, bottom. The opening (x 2
-- to 60, y 0 to 58 of the 62 px picture) shows the icon from 3% to 97%.
local PORTRAIT_COORDS = { 0.03 - 2 * 0.94 / 58, 0.03 + 60 * 0.94 / 58, 0.03, 0.03 + 62 * 0.94 / 58 }
local ROW = 27
local HEADER = 34
local CONTROL_X = 236 -- where a row's control starts, from the page's left
local SLIDER_WIDTH = 200
local CELL, GAP = 14, 3 -- the side picker's squares
local PICKER_ROW = 3 * CELL + 2 * GAP + 8
local TABS = { "Following", "Look", "Loot" }
local PROFILE_WIDTH = 130 -- "Settings for": All characters, This character
local GOLD, GREY = { 1, 0.82, 0 }, { 0.5, 0.5, 0.5 }

local panel, inset, buildError
local pages = {}
local rows = {} -- every row, for the hover highlight and its tooltip
local controls = {} -- [setting key] = control; control.refresh(control) shows the setting
local buttons = {} -- [name] = button
local dimRows = {} -- rows that do nothing while another setting is off: row.dimWhen()
local texts = {} -- the lines the window writes itself
local learnedRows = {} -- [kind] = row with the count on its right
local tabs
local hovered, hoverSince, statusSince = nil, 0, 0
local refreshing = false
local forgetArmedUntil

-- Which of the game's newer templates this client had (for tests and diagnosis).
Options.modern = {}

local function ClickSound()
	if SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON then
		pcall(PlaySound, SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	end
end

local function HasAtlas(name)
	return ns.AtlasInfo(name) ~= nil
end

-- A frame from one of the game's templates, or nil when this client does not have it.
local function TryFrame(kind, name, parent, template)
	local ok, made = pcall(CreateFrame, kind, name, parent, template)
	if ok and type(made) == "table" then
		return made
	end
	return nil
end

local function Color(fontString, c)
	fontString:SetTextColor(c[1], c[2], c[3])
end

-- ---------------------------------------------------------------------------
-- Rows and headers
-- ---------------------------------------------------------------------------

local function NewPage()
	local page = CreateFrame("Frame", nil, inset)
	page:SetPoint("TOPLEFT", inset, "TOPLEFT", 0, 0)
	page:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", 0, 0)
	page.y = -4
	page:Hide()
	pages[#pages + 1] = page
	return page
end

-- A section title with the game's divider under it.
local function NewHeader(page, text)
	local title = page:CreateFontString(nil, "ARTWORK", "GameFontHighlightLarge")
	title:SetPoint("TOPLEFT", page, "TOPLEFT", 16, page.y - 10)
	title:SetText(text)
	local divider = page:CreateTexture(nil, "ARTWORK")
	if HasAtlas("Options_HorizontalDivider") then
		divider:SetAtlas("Options_HorizontalDivider", true)
	else
		divider:SetColorTexture(1, 0.82, 0, 0.25)
		divider:SetHeight(1)
	end
	divider:SetPoint("TOPLEFT", page, "TOPLEFT", 12, page.y - 30)
	divider:SetPoint("TOPRIGHT", page, "TOPRIGHT", -12, page.y - 30)
	page.y = page.y - HEADER
	return title
end

local function NewRow(page, text, tooltip, height)
	height = height or ROW
	local row = CreateFrame("Frame", nil, page)
	row:SetPoint("TOPLEFT", page, "TOPLEFT", 8, page.y)
	row:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, page.y)
	row:SetHeight(height)
	row.hover = row:CreateTexture(nil, "BACKGROUND")
	row.hover:SetAllPoints(row)
	row.hover:SetColorTexture(1, 1, 1, 0.07)
	row.hover:Hide()
	row.text = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	row.text:SetPoint("LEFT", row, "LEFT", 10, 0)
	row.text:SetWidth(CONTROL_X - 24)
	row.text:SetJustifyH("LEFT")
	row.text:SetWordWrap(false)
	row.text:SetText(text)
	row.title, row.tooltip = text, tooltip
	rows[#rows + 1] = row
	page.y = page.y - height
	return row
end

-- Where a row's control goes (rows start 8 pixels into the page).
local function AtControl(region, row, dx)
	region:SetPoint("LEFT", row, "LEFT", CONTROL_X - 8 + (dx or 0), 0)
end

local function NewButton(parent, name, text, width, onClick)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(width, 22)
	button:SetText(text)
	button:SetScript("OnClick", function()
		ClickSound()
		ns.Safe("options", onClick)
	end)
	buttons[name] = button
	return button
end

-- Marks a row that does nothing while another setting is off: its name grey
-- then, with a note in its tooltip.
local function DimWhen(row, when, note)
	row.dimWhen, row.dimNote = when, note
	dimRows[#dimRows + 1] = row
	return row
end

-- ---------------------------------------------------------------------------
-- Controls
-- ---------------------------------------------------------------------------

-- The game's minimal tick box (as in its Settings panel), or the older one. The
-- minimal one draws its own tick, shown from the setting itself, so the tick
-- always matches what is saved.
local function NewCheckbox(parent, size)
	local check
	if HasAtlas("checkbox-minimal") and HasAtlas("checkmark-minimal") then
		check = CreateFrame("CheckButton", nil, parent)
		check:SetSize(size, size)
		check:SetNormalAtlas("checkbox-minimal")
		check:SetPushedAtlas("checkbox-minimal")
		local mark = check:CreateTexture(nil, "OVERLAY")
		mark:SetAtlas("checkmark-minimal")
		mark:SetAllPoints(check)
		mark:Hide()
		check.mark = mark
		Options.modern.checkbox = true
	else
		check = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
		check:SetSize(size, size)
		if check.Text then
			check.Text:SetText("")
		end
	end
	return check
end

local function ShowTick(check, value)
	check:SetChecked(value == true)
	if check.mark then
		check.mark:SetShown(value == true)
	end
end

-- A tick box: get() gives its state, set(value) changes it.
local function Checkbox(parent, key, size, get, set)
	local check = NewCheckbox(parent, size)
	check.key = key
	check:SetScript("OnClick", function(self)
		ClickSound()
		ns.Safe("options", set, not get())
		ShowTick(self, get()) -- what was saved, whatever happened
	end)
	check.refresh = function(self)
		ShowTick(self, get())
	end
	controls[key] = check
	return check
end

local function FlagRow(page, text, key, tooltip)
	local row = NewRow(page, text, tooltip)
	local check = Checkbox(row, key, 26, function()
		return ns.settings[key]
	end, function(value)
		ns.SetFlag(key, value)
	end)
	AtControl(check, row, -4)
	row.check = check
	return row, check
end

-- A slider with its value on the right: the game's minimal slider with
-- steppers, or the older slider. get() and set(value) in the slider's own units.
local function SliderRow(page, text, key, low, high, step, format, tooltip, get, set)
	local row = NewRow(page, text, tooltip)
	local function Changed(value)
		if not refreshing and math.abs(get() - value) > 1e-6 then
			ns.Safe("options", set, value)
		end
	end
	local mixin = MinimalSliderWithSteppersMixin
	local slider = TryFrame("Frame", nil, row, "MinimalSliderWithSteppersTemplate")
	if slider and type(slider.Init) == "function" and type(slider.RegisterCallback) == "function"
		and type(mixin) == "table" and type(mixin.Event) == "table" and type(mixin.Label) == "table" then
		slider:SetSize(SLIDER_WIDTH, ROW - 2)
		AtControl(slider, row)
		slider:Init(get(), low, high, math.floor((high - low) / step + 0.5), { [mixin.Label.Right] = format })
		slider:RegisterCallback(mixin.Event.OnValueChanged, function(_, value)
			Changed(value)
		end, slider)
		if slider.RightText then
			slider.RightText:SetFontObject("GameFontHighlight")
		end
		slider.refresh = function(self)
			self:SetValue(get())
		end
		Options.modern.slider = true
	else
		if slider then
			slider:Hide()
		end
		slider = CreateFrame("Slider", nil, row, "UISliderTemplateWithLabels")
		slider:SetSize(SLIDER_WIDTH - 30, 17)
		AtControl(slider, row, 8)
		slider:SetMinMaxValues(low, high)
		slider:SetValueStep(step)
		slider:SetObeyStepOnDrag(true)
		slider.Low:SetText("")
		slider.High:SetText("")
		slider.Text:SetText("")
		slider.valueText = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		slider.valueText:SetPoint("LEFT", slider, "RIGHT", 12, 0)
		slider:SetScript("OnValueChanged", function(self, value)
			self.valueText:SetText(format(value))
			Changed(value)
		end)
		slider.refresh = function(self)
			self:SetValue(get())
			self.valueText:SetText(format(get()))
		end
	end
	slider.key, slider.label = key, text
	controls[key] = slider
	return row, slider
end

-- A choice of a few words (ns.CHOICES[key]): the game's dropdown menu, or a
-- button that goes round them. words: the ones offered (default: all).
-- When the setting is none of them, the dropdown says `other`.
local function ChoiceRow(page, text, key, width, tooltip, words, other)
	local row = NewRow(page, text, tooltip)
	words = words or ns.CHOICES[key].words
	local function Choose(word)
		ns.Safe("options", ns.SetChoice, key, word)
	end
	local dropdown = TryFrame("DropdownButton", nil, row, "WowStyle1DropdownTemplate")
	if dropdown and type(dropdown.SetupMenu) == "function" and type(dropdown.GenerateMenu) == "function" then
		dropdown:SetWidth(width)
		AtControl(dropdown, row)
		if other and type(dropdown.SetDefaultText) == "function" then
			dropdown:SetDefaultText(other)
		end
		dropdown:SetupMenu(function(_, root)
			for _, word in ipairs(words) do
				root:CreateRadio(ns.ShortLabel(key, word), function(value)
					return ns.settings[key] == value
				end, Choose, word)
			end
		end)
		dropdown.refresh = function(self)
			-- While its menu is open, the menu updates the text itself after a choice.
			if not (type(self.IsMenuOpen) == "function" and self:IsMenuOpen()) then
				self:GenerateMenu()
			end
		end
		Options.modern.dropdown = true
	else
		if dropdown then
			dropdown:Hide()
		end
		dropdown = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
		dropdown:SetSize(width, 22)
		AtControl(dropdown, row)
		dropdown:SetScript("OnClick", function()
			ClickSound()
			local index = 0
			for i, word in ipairs(words) do
				if word == ns.settings[key] then
					index = i
				end
			end
			Choose(words[index % #words + 1])
		end)
		dropdown.refresh = function(self)
			self:SetText(ns.ShortLabel(key, ns.settings[key]))
		end
	end
	dropdown.key, dropdown.label, dropdown.words = key, text, words
	controls[key] = dropdown
	return row, dropdown
end

-- ---------------------------------------------------------------------------
-- The side picker: eight squares round the cursor (a small cross in the middle)
-- ---------------------------------------------------------------------------

local CELL_PLACE = {
	TOPLEFT = { 0, 0 }, TOP = { 1, 0 }, TOPRIGHT = { 2, 0 },
	LEFT = { 0, 1 }, RIGHT = { 2, 1 },
	BOTTOMLEFT = { 0, 2 }, BOTTOM = { 1, 2 }, BOTTOMRIGHT = { 2, 2 },
}

-- A square with a thin grey edge.
local function DrawBox(frame)
	local edge = frame:CreateTexture(nil, "BACKGROUND")
	edge:SetAllPoints(frame)
	edge:SetColorTexture(0.4, 0.4, 0.4, 1)
	local fill = frame:CreateTexture(nil, "BORDER")
	fill:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
	fill:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
	fill:SetColorTexture(0.06, 0.06, 0.06, 0.95)
	local glow = frame:CreateTexture(nil, "HIGHLIGHT")
	glow:SetAllPoints(fill)
	glow:SetColorTexture(1, 1, 1, 0.2)
	frame.fill = fill
end

local function SideRow(page, tooltip)
	local row = NewRow(page, "Side", tooltip, PICKER_ROW)
	local picker = CreateFrame("Frame", nil, row)
	picker:SetSize(3 * CELL + 2 * GAP, 3 * CELL + 2 * GAP)
	AtControl(picker, row)
	picker.cells = {}
	for _, side in ipairs(ns.CHOICES.side.words) do
		local cell = CreateFrame("Button", nil, picker)
		cell:SetSize(CELL, CELL)
		local column, line = CELL_PLACE[side][1], CELL_PLACE[side][2]
		cell:SetPoint("TOPLEFT", picker, "TOPLEFT", column * (CELL + GAP), -line * (CELL + GAP))
		DrawBox(cell)
		cell.side = side
		cell:SetScript("OnClick", function(self)
			ClickSound()
			ns.Safe("options", ns.SetChoice, "side", self.side)
		end)
		picker.cells[side] = cell
	end
	local mid = (CELL + GAP) + CELL / 2
	for _, size in ipairs({ { 10, 2 }, { 2, 10 } }) do
		local bar = picker:CreateTexture(nil, "ARTWORK")
		bar:SetColorTexture(1, 1, 1, 0.9)
		bar:SetSize(size[1], size[2])
		bar:SetPoint("CENTER", picker, "TOPLEFT", mid, -mid)
	end
	picker.text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	picker.text:SetPoint("LEFT", picker, "RIGHT", 12, 0)
	picker.refresh = function(self)
		for side, cell in pairs(self.cells) do
			if side == ns.settings.side then
				cell.fill:SetColorTexture(1, 0.82, 0, 0.9)
			else
				cell.fill:SetColorTexture(0.06, 0.06, 0.06, 0.95)
			end
		end
		self.text:SetText("Sits " .. ns.Label("side", ns.settings.side) .. " of the cursor")
	end
	picker.key = "side"
	controls.side = picker
	return row
end

-- ---------------------------------------------------------------------------
-- Color swatches
-- ---------------------------------------------------------------------------

local function PickColor(which)
	local picker = ColorPickerFrame
	if not picker or type(picker.SetupColorPickerAndShow) ~= "function" then
		ns.Print("the game's color picker is not available on this client. " .. "|cffffd100/trail " .. which .. " #1a1a1a|r sets the color.")
		return
	end
	local r, g, b = ns.GetColor(which)
	picker:SetupColorPickerAndShow({
		r = r,
		g = g,
		b = b,
		swatchFunc = function()
			local nr, ng, nb = picker:GetColorRGB()
			ns.SetColor(which, nr, ng, nb)
		end,
		cancelFunc = function(previous)
			if type(previous) == "table" then
				ns.SetColor(which, previous.r, previous.g, previous.b)
			end
		end,
	})
end

local function SwatchRow(page, text, which, tooltip)
	local row = NewRow(page, text, tooltip)
	local swatch = CreateFrame("Button", nil, row)
	swatch:SetSize(20, 20)
	AtControl(swatch, row)
	local edge = swatch:CreateTexture(nil, "BACKGROUND")
	edge:SetAllPoints(swatch)
	edge:SetColorTexture(0.5, 0.5, 0.5, 1)
	swatch.color = swatch:CreateTexture(nil, "ARTWORK")
	swatch.color:SetPoint("TOPLEFT", swatch, "TOPLEFT", 2, -2)
	swatch.color:SetPoint("BOTTOMRIGHT", swatch, "BOTTOMRIGHT", -2, 2)
	local shine = swatch:CreateTexture(nil, "HIGHLIGHT")
	shine:SetAllPoints(swatch.color)
	shine:SetColorTexture(1, 1, 1, 0.25)
	swatch.caption = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	swatch.caption:SetPoint("LEFT", swatch, "RIGHT", 8, 0)
	swatch:SetScript("OnClick", function()
		ClickSound()
		ns.Safe("options", PickColor, which)
	end)
	swatch.refresh = function(self)
		local r, g, b = ns.GetColor(which)
		self.color:SetColorTexture(r, g, b, 1)
		self.caption:SetText(ns.Hex(ns.settings[which]))
	end
	swatch.key, swatch.which = which, which
	controls[which] = swatch
	return row
end

local function OpacityRow(page, text, which, key, tooltip)
	return SliderRow(page, text, key, 0, 100, 1, function(value)
		return math.floor(value + 0.5) .. "%"
	end, tooltip, function()
		return math.floor(ns.settings[which][4] * 100 + 0.5)
	end, function(value)
		ns.SetOpacity(which, value / 100)
	end)
end

-- ---------------------------------------------------------------------------
-- The pages
-- ---------------------------------------------------------------------------

local function OwnColorsOff()
	return not ns.settings.styled
end
local OWN_COLORS_NOTE = "Own colors is off, so tooltips have the game's look: tick Own colors to use these."

local function BuildFollowing(page)
	NewHeader(page, "How it follows")
	ChoiceRow(page, "Movement", "mode", 140,
		"Stick: moves with the cursor, no delay.\nGlide: trails a little behind and catches up, smoothly.\nStay: opens beside the cursor, then holds still.")
	NewHeader(page, "Where it sits")
	SideRow(page, "Click a square: the tooltip sits on that side of the cursor (the cross in the middle).")
	FlagRow(page, "Flip at the screen's edges", "flip",
		"Near an edge of the screen, the tooltip goes to the other side of the cursor instead, if it fits there.")
	SliderRow(page, "Distance", "distance", ns.LIMITS.distance[1], ns.LIMITS.distance[2], 1, function(value)
		return math.floor(value + 0.5) .. " px"
	end, "How far the tooltip sits from the tip of the cursor.", function()
		return ns.settings.distance
	end, function(value)
		ns.SetNumber("distance", value)
	end)
	NewHeader(page, "Which tooltips")
	ChoiceRow(page, "Follow", "scope", 170,
		"Every corner tooltip: everything the game would put in its corner of the screen (the world, unit frames, the minimap, bars and the rest).\nOnly the world: players, creatures and objects.\n\nTooltips the game puts elsewhere (action buttons, bags) are never moved.")
	FlagRow(page, "In combat too", "inCombat",
		"Off: in combat, new tooltips stay in the game's corner, and one already following stops where it is.")
	local row = NewRow(page, "Minimap button", "Show or hide the minimap button. /trail opens this window either way.")
	local check = Checkbox(row, "minimap", 26, function()
		return not ns.db.minimap.hide
	end, function(value)
		ns.SetMinimapShown(value)
	end)
	AtControl(check, row, -4)
	texts.leatrix = page:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	texts.leatrix:SetPoint("TOPLEFT", page, "TOPLEFT", 18, page.y - 6)
	texts.leatrix:SetWidth(WIDTH - 50)
	texts.leatrix:SetJustifyH("LEFT")
	texts.leatrix:SetText("|cffff8020Leatrix Plus is also moving the tooltips of things in the world, and for those it wins.|r Set its Interface > Enhance tooltip > Configure > Anchor to None to let TipTrail handle them.")
	page.y = page.y - 36
end

local function BuildLook(page)
	NewHeader(page, "Preset")
	local words = {}
	for _, word in ipairs(ns.CHOICES.preset.words) do
		if word ~= "custom" then
			words[#words + 1] = word
		end
	end
	ChoiceRow(page, "Preset", "preset", 140,
		"Default: the game's own look, nothing added.\nGatherer: what creatures skin for and what pools, veins and herbs give, on an earthy tint.\nDark: near-black and solid.\nGlass: dark and see-through.\n\nChanging a color or a tick afterwards makes it Custom.",
		words, "Custom")
	texts.presetNote = page:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	texts.presetNote:SetPoint("TOPLEFT", page, "TOPLEFT", CONTROL_X, page.y - 2)
	page.y = page.y - 20
	NewHeader(page, "Colors")
	FlagRow(page, "Own colors", "styled", "Off: tooltips have the game's own look. On: the background and border below.")
	DimWhen(SwatchRow(page, "Background", "background", "The color behind the tooltip's text. Click to pick."), OwnColorsOff, OWN_COLORS_NOTE)
	DimWhen(OpacityRow(page, "Background opacity", "background", "backgroundOpacity", "0%: see-through. 100%: solid."), OwnColorsOff, OWN_COLORS_NOTE)
	DimWhen(SwatchRow(page, "Border", "border", "The color of the tooltip's edge. Click to pick."), OwnColorsOff, OWN_COLORS_NOTE)
	DimWhen(OpacityRow(page, "Border opacity", "border", "borderOpacity", "0%: no edge. 100%: solid."), OwnColorsOff, OWN_COLORS_NOTE)
end

local LEARNED = {
	{ key = "drops", label = "Creatures killed" },
	{ key = "mobs", label = "Creatures skinned" },
	{ key = "pools", label = "Fishing pools" },
	{ key = "nodes", label = "Veins and herbs" },
	{ key = "water", label = "Open water" },
}

-- What Forget clears, for its tooltip: depends on whose numbers are shown.
local function ForgetTooltip()
	if ns.settings.lootFrom == "character" then
		return "Clears every number this character learned. What all your characters learned stays. It cannot be undone. Click twice."
	end
	return "Clears every number learned, on all your characters (each one's own numbers too). It cannot be undone. Click twice."
end

local function BuildLoot(page)
	NewHeader(page, "On tooltips")
	FlagRow(page, "Show kills and drops", "kills",
		"Under a creature you or your group killed: how many times, how many of those corpses you looted, and the three items they held most often, each with how often. Names and shares in the item's quality color.")
	FlagRow(page, "Show gatherer lines", "gatherer",
		"Under a creature's tooltip, what it skins for; under a fishing pool's, a vein's or an herb's, what it gives. Each with how often, the three most common, from what you have gathered yourself.")
	NewHeader(page, "Learning")
	FlagRow(page, "Learn from my loot", "learn",
		"Notes the creatures you kill and what their corpses hold, and what your skinning, fishing, mining and herb gathering give you. The game tells addons nothing about drop rates, so this is where the numbers come from.")
	ChoiceRow(page, "Numbers from", "lootFrom", 140,
		"All characters: what every character of this account learned, together.\nThis character: only what the character you are playing learned itself.\n\nBoth are always kept: switching shows the other at once.")
	NewHeader(page, "Learned so far")
	for _, item in ipairs(LEARNED) do
		local row = NewRow(page, item.label, "From your own loot. Numbers from (above) picks whose: all your characters', or this character's.", 22)
		row.text:SetFontObject("GameFontHighlight")
		row.value = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		AtControl(row.value, row)
		learnedRows[item.key] = row
	end
	page.y = page.y - 4
	local row = NewRow(page, "Forget what was learned", ForgetTooltip())
	learnedRows.forget = row
	local forget = NewButton(row, "forget", "Forget", 120, function()
		local now = GetTime()
		if forgetArmedUntil and now <= forgetArmedUntil then
			forgetArmedUntil = nil
			local cleared, newer = ns.Learn.Forget()
			if cleared and not newer then
				ns.Print(ns.settings.lootFrom == "character" and "what this character learned is forgotten (all characters' numbers stay). Learning starts again from your next loot."
					or "everything learned is forgotten, on every character. Learning starts again from your next loot.")
			end
		else
			forgetArmedUntil = now + 5
		end
		Options.Refresh()
	end)
	AtControl(forget, row)
	texts.keep = page:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	texts.keep:SetPoint("TOPLEFT", page, "TOPLEFT", 18, page.y - 8)
	texts.keep:SetWidth(WIDTH - 50)
	texts.keep:SetJustifyH("LEFT")
	texts.keep:SetText("What is learned is kept through every update of TipTrail, and Reset leaves it alone. Only Forget clears it.")
	page.y = page.y - 40
end

-- "Settings for": all characters, or this character only, above the tabs. The
-- game's dropdown, or on an older client a button that switches between the two.
local PROFILE_LABELS = { all = "All characters", character = "This character" }

local function ProfileWord()
	return ns.OwnSettings() and "character" or "all"
end

local function ChooseProfile(word)
	if not ns.SetOwnSettings(word == "character") then
		ns.Print("the game has not said this character's name yet. Try again in a moment.")
	end
end

local function ProfileControl(parent)
	local dropdown = TryFrame("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
	if dropdown and type(dropdown.SetupMenu) == "function" and type(dropdown.GenerateMenu) == "function" then
		dropdown:SetWidth(PROFILE_WIDTH)
		dropdown:SetupMenu(function(_, root)
			for _, word in ipairs({ "all", "character" }) do
				root:CreateRadio(PROFILE_LABELS[word], function(value)
					return ProfileWord() == value
				end, function(value)
					ns.Safe("options", ChooseProfile, value)
				end, word)
			end
		end)
		dropdown.refresh = function(self)
			if not (type(self.IsMenuOpen) == "function" and self:IsMenuOpen()) then
				self:GenerateMenu()
			end
		end
		Options.modern.dropdown = true
	else
		if dropdown then
			dropdown:Hide()
		end
		dropdown = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
		dropdown:SetSize(PROFILE_WIDTH, 22)
		dropdown:SetScript("OnClick", function(self)
			ClickSound()
			ns.Safe("options", ChooseProfile, ProfileWord() == "all" and "character" or "all")
			self:SetText(PROFILE_LABELS[ProfileWord()])
		end)
		dropdown.refresh = function(self)
			self:SetText(PROFILE_LABELS[ProfileWord()])
		end
	end
	controls.profile = dropdown
	return dropdown
end

local function HideTip(self)
	if GameTooltip:IsOwned(self) then
		GameTooltip:Hide()
	end
end

local function ProfileTooltip(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText("Settings for", 1, 1, 1)
	GameTooltip:AddLine("All characters: every character on this account has the same settings: how tooltips follow, their look, the lines under them, the minimap button.", 1, 0.82, 0, true)
	GameTooltip:AddLine("This character: " .. (ns.character and ns.Echo(ns.character) or "this character")
		.. " keeps its own. The first time, they start as a copy of the shared ones; going back to All characters keeps them for next time.", 1, 0.82, 0, true)
	GameTooltip:AddLine("What was learned is kept apart from this: see Numbers from on the Loot tab.", 0.6, 0.6, 0.6, true)
	GameTooltip:Show()
end

local function MasterTooltip(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText("Following", 1, 1, 1)
	GameTooltip:AddLine("On: tooltips follow the mouse cursor. Off: they sit in the game's corner. Right-click the minimap button does the same.", 1, 0.82, 0, true)
	GameTooltip:Show()
end

-- ---------------------------------------------------------------------------
-- Hover: the row under the mouse is lit and shows its tooltip
-- ---------------------------------------------------------------------------

local function SetHovered(row)
	if row == hovered then
		return
	end
	if hovered then
		hovered.hover:Hide()
		if GameTooltip:IsOwned(hovered) then
			GameTooltip:Hide()
		end
	end
	hovered = row
	if row then
		row.hover:Show()
		GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
		GameTooltip:SetText(row.title, 1, 1, 1)
		GameTooltip:AddLine(row.tooltip, 1, 0.82, 0, true)
		if row.dimWhen and row.dimWhen() then
			GameTooltip:AddLine(row.dimNote, 0.6, 0.6, 0.6, true)
		end
		GameTooltip:Show()
	end
end

local function UpdateHover()
	local over
	for _, row in ipairs(rows) do
		if row:IsVisible() and row:IsMouseOver() then
			over = row
			break
		end
	end
	SetHovered(over)
end
Options.UpdateHover = UpdateHover

-- ---------------------------------------------------------------------------
-- Tabs
-- ---------------------------------------------------------------------------

local function ShowPage(id)
	for i, page in ipairs(pages) do
		page:SetShown(i == id)
	end
	Options.tab = id
	SetHovered(nil)
end

-- The game's tab system (tabs hanging below the window, as on its spellbook), or plain buttons.
local function BuildTabs()
	local system = TryFrame("Frame", nil, panel, "TabSystemTemplate")
	if system and type(system.AddTab) == "function" and type(system.SetTabSelectedCallback) == "function" and type(system.SetTab) == "function" then
		system.minTabWidth, system.maxTabWidth = 90, 150
		system:SetPoint("TOPLEFT", panel, "BOTTOMLEFT", 22, 2)
		for _, name in ipairs(TABS) do
			system:AddTab(name)
		end
		system:SetTabSelectedCallback(function(id)
			ShowPage(id)
			return false
		end)
		tabs = { system = system }
		function tabs.Select(id)
			system:SetTab(id)
		end
		Options.modern.tabs = true
	else
		if system then
			system:Hide()
		end
		local list = {}
		tabs = { buttons = list }
		function tabs.Select(id)
			ShowPage(id)
			for i, button in ipairs(list) do
				button:SetEnabled(i ~= id)
			end
		end
		for i, name in ipairs(TABS) do
			local button = NewButton(panel, "tab" .. i, name, 100, function()
				tabs.Select(i)
			end)
			button:SetPoint("TOPLEFT", panel, "BOTTOMLEFT", 14 + (i - 1) * 104, -2)
			list[i] = button
		end
	end
	tabs.Select(1)
end

function Options.SelectTab(id)
	if tabs and pages[id] then
		tabs.Select(id)
	end
end

function Options.Tabs()
	return tabs
end

-- ---------------------------------------------------------------------------
-- The window
-- ---------------------------------------------------------------------------

-- The game's portrait frame with its inset and button bar, or the plain panel.
local function NewWindow()
	local frame = TryFrame("Frame", "TipTrailOptions", UIParent, "ButtonFrameTemplate")
	if frame and type(frame.Inset) == "table" and type(frame.PortraitContainer) == "table" then
		Options.modern.frame = true
		if type(frame.SetPortraitToAsset) == "function" then
			pcall(frame.SetPortraitToAsset, frame, ns.ICON)
			-- The portrait's round opening is 58 px wide in a 62 px picture and
			-- sits 2 px above its middle: fit the icon's middle 94% into it.
			if type(frame.SetPortraitTexCoord) == "function" then
				pcall(frame.SetPortraitTexCoord, frame, PORTRAIT_COORDS[1], PORTRAIT_COORDS[2], PORTRAIT_COORDS[3], PORTRAIT_COORDS[4])
			end
		end
		if type(frame.CloseButton) == "table" then
			frame.CloseButton:SetScript("OnClick", function()
				frame:Hide()
			end)
		end
		return frame, frame.Inset
	end
	if frame then
		frame:Hide()
	end
	frame = CreateFrame("Frame", "TipTrailOptions", UIParent, "DefaultPanelTemplate")
	local close = CreateFrame("Button", nil, frame, "UIPanelCloseButtonDefaultAnchors")
	close:SetScript("OnClick", function()
		frame:Hide()
	end)
	local area = CreateFrame("Frame", nil, frame)
	area:SetPoint("TOPLEFT", frame, "TOPLEFT", 4, -INSET_TOP)
	area:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -6, INSET_BOTTOM)
	return frame, area
end

-- The box to point at: it shows a tooltip the way the game shows corner
-- tooltips, in the look chosen, with sample gatherer lines when they are on.
local function TryTooltip(box)
	GameTooltip_SetDefaultAnchor(GameTooltip, box)
	GameTooltip:SetText(ns.title, 1, 0.82, 0)
	GameTooltip:AddLine(ns.Describe() .. ".", 1, 1, 1, true)
	if ns.settings.enabled and ns.settings.scope == "world" then
		GameTooltip:AddLine("This box is not in the world, so with \"Only the world\" its tooltip stays in the corner.", 0.8, 0.8, 0.8, true)
	end
	if ns.settings.kills then
		for _, line in ipairs(ns.Gatherer.Lines(Options.KILL_SAMPLE)) do
			GameTooltip:AddDoubleLine(line.left, line.right, line.lr, line.lg, line.lb, line.rr, line.rg, line.rb)
		end
	end
	if ns.settings.gatherer then
		for _, line in ipairs(ns.Gatherer.Lines(Options.SAMPLE)) do
			GameTooltip:AddDoubleLine(line.left, line.right, line.lr, line.lg, line.lb, line.rr, line.rg, line.rb)
		end
	end
	if ns.settings.kills or ns.settings.gatherer then
		GameTooltip:AddLine("(a sample: real creatures show what you have killed and skinned)", 0.6, 0.6, 0.6, true)
	end
	GameTooltip:AddLine("Move the mouse about.", 0.8, 0.8, 0.8)
	GameTooltip:Show()
end

-- A made-up view for the sample kill lines: an item of each common quality,
-- to show their colors (the game's own items, by ID).
Options.KILL_SAMPLE = {
	kind = "drop", k = 42, n = 35, items = { [2589] = 13, [4865] = 11, [2213] = 1 },
	names = { [2589] = { name = "Linen Cloth", quality = 1 }, [4865] = { name = "Ruined Pelt", quality = 0 },
		[2213] = { name = "Worn Mail Belt", quality = 2 } },
}

-- A made-up view for the sample lines (the game's leathers, by item ID).
Options.SAMPLE = {
	kind = "skin", n = 23, items = { [2318] = 17, [783] = 4, [2934] = 3 },
	names = { [2318] = { name = "Light Leather", quality = 1 }, [783] = { name = "Light Hide", quality = 1 },
		[2934] = { name = "Ruined Leather Scraps", quality = 0 } },
}

local function BuildBottom()
	texts.status = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	texts.status:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 14, 9)
	texts.status:SetWidth(WIDTH - 220)
	texts.status:SetJustifyH("LEFT")
	texts.status:SetWordWrap(false)
	local box = CreateFrame("Button", nil, panel)
	box:SetSize(170, 20)
	box:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -10, 4)
	DrawBox(box)
	box.label = box:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	box.label:SetPoint("CENTER", box, "CENTER", 0, 0)
	box.label:SetText("Point here to try it")
	box:SetScript("OnEnter", function(self)
		ns.Safe("options", TryTooltip, self)
	end)
	box:SetScript("OnLeave", function(self)
		if GameTooltip:IsOwned(self) then
			GameTooltip:Hide()
		end
	end)
	buttons.try = box
end

local function Build()
	panel, inset = NewWindow()
	panel:Hide()
	panel:SetSize(WIDTH, HEIGHT)
	panel:SetPoint("CENTER", UIParent, "CENTER", 0, 30)
	panel:SetFrameStrata("DIALOG")
	panel:SetToplevel(true)
	panel:EnableMouse(true)
	panel:SetMovable(true)
	panel:SetClampedToScreen(true)
	panel:RegisterForDrag("LeftButton")
	panel:SetScript("OnDragStart", function(self)
		self:StartMoving()
	end)
	panel:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
	end)
	if type(panel.SetTitle) == "function" then
		panel:SetTitle(ns.title)
	end
	if UISpecialFrames then
		tinsert(UISpecialFrames, "TipTrailOptions") -- Escape closes it
	end

	-- Above the inset: the switch for following, and the version.
	local master = Checkbox(panel, "enabled", 30, function()
		return ns.settings.enabled
	end, function(value)
		ns.SetFlag("enabled", value)
	end)
	master:SetPoint("TOPLEFT", panel, "TOPLEFT", 62, -26)
	master:SetScript("OnEnter", MasterTooltip)
	master:SetScript("OnLeave", HideTip)
	texts.master = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	texts.master:SetPoint("LEFT", master, "RIGHT", 2, 0)
	texts.version = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	texts.version:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -14, -36)
	texts.version:SetText("v" .. tostring(ns.version))
	-- Left of the version: whose settings these are.
	local profile = ProfileControl(panel)
	profile:SetPoint("RIGHT", texts.version, "LEFT", -12, 0)
	texts.profile = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	texts.profile:SetPoint("RIGHT", profile, "LEFT", -6, 0)
	texts.profile:SetText("Settings for")
	local profileHover = CreateFrame("Frame", nil, panel)
	profileHover:SetPoint("TOPLEFT", texts.profile, "TOPLEFT", -4, 6)
	profileHover:SetPoint("BOTTOMRIGHT", texts.profile, "BOTTOMRIGHT", 4, -6)
	profileHover:EnableMouse(true)
	profileHover:SetScript("OnEnter", ProfileTooltip)
	profileHover:SetScript("OnLeave", HideTip)
	buttons.profileHover = profileHover

	BuildFollowing(NewPage())
	BuildLook(NewPage())
	BuildLoot(NewPage())
	BuildBottom()
	BuildTabs()

	-- Hooked, not set: the game's frame may have scripts of its own.
	panel:HookScript("OnShow", function()
		Options.Refresh()
	end)
	panel:HookScript("OnHide", function()
		SetHovered(nil)
		forgetArmedUntil = nil
	end)
	panel:HookScript("OnUpdate", function(_, elapsed)
		hoverSince = hoverSince + elapsed
		statusSince = statusSince + elapsed
		if hoverSince >= 0.05 then
			hoverSince = 0
			UpdateHover()
		end
		if statusSince >= 0.5 then
			statusSince = 0
			if forgetArmedUntil and GetTime() > forgetArmedUntil then
				forgetArmedUntil = nil
				Options.Refresh()
			end
		end
	end)
end

-- ---------------------------------------------------------------------------
-- Showing the settings
-- ---------------------------------------------------------------------------

local function RefreshLearned()
	local t = ns.Learn.Totals()
	local P = ns.Learn.Plural
	learnedRows.mobs.value:SetText(t.skins > 0 and (P(t.mobs, "kind", "kinds") .. ", " .. P(t.skins, "skin", "skins")) or "none yet")
	learnedRows.pools.value:SetText(t.catches > 0 and (P(t.pools, "pool", "pools") .. ", " .. P(t.catches, "catch", "catches")) or "none yet")
	learnedRows.nodes.value:SetText(t.gathered > 0 and (P(t.nodes, "kind", "kinds") .. ", " .. P(t.gathered, "time", "times")) or "none yet")
	learnedRows.water.value:SetText(t.water > 0 and (P(t.zones, "zone", "zones") .. ", " .. P(t.water, "catch", "catches")) or "none yet")
	learnedRows.drops.value:SetText(t.kills > 0 and (P(t.killed, "kind", "kinds") .. ", " .. P(t.kills, "kill", "kills") .. ", " .. t.looted .. " looted") or "none yet")
	learnedRows.forget.tooltip = ForgetTooltip()
	local forget = buttons.forget
	if ns.Learn.IsReadOnly() then
		forget:SetText("Forget")
		forget:SetEnabled(false)
	elseif forgetArmedUntil then
		forget:SetText("Click again")
		forget:SetEnabled(true)
	else
		forget:SetText("Forget")
		forget:SetEnabled(t.skins + t.catches + t.gathered + t.water + t.kills > 0)
	end
end

function Options.Refresh()
	if not panel then
		return
	end
	refreshing = true
	for _, control in pairs(controls) do
		ns.Safe("options", control.refresh, control)
	end
	refreshing = false
	for _, row in ipairs(dimRows) do
		Color(row.text, row.dimWhen() and GREY or GOLD)
	end
	local s = ns.settings
	if s.enabled then
		texts.master:SetText("Following: ON")
		texts.master:SetTextColor(0.25, 1, 0.25)
	else
		texts.master:SetText("Following: OFF")
		texts.master:SetTextColor(1, 0.3, 0.3)
	end
	texts.presetNote:SetText(ns.CHOICES.preset.notes[s.preset] or "")
	texts.leatrix:SetShown(ns.LeatrixMovesTooltips())
	texts.status:SetText(s.enabled and ("Now: " .. ns.Describe() .. ".") or "Now: off, tooltips sit in the game's corner.")
	RefreshLearned()
end

-- Opens or closes the window. If it cannot be built on this client, says so and
-- points at the slash commands, which do everything the window does.
function Options.Toggle()
	if not panel and not buildError then
		local ok, err = pcall(Build)
		if not ok then
			buildError = tostring(err)
			pcall(ns.LogError, "options", err)
			if panel then
				pcall(panel.Hide, panel)
			end
			panel = nil
		end
	end
	if buildError then
		ns.Print("the settings window could not be built (" .. ns.Echo(buildError) .. "). |cffffd100/trail help|r lists the same settings as commands.")
		return false
	end
	panel:SetShown(not panel:IsShown())
	return true
end

function Options.IsShown()
	return panel ~= nil and panel:IsShown()
end

-- Every control, by its setting's key ("enabled", "mode", "side", "flip",
-- "distance", "scope", "inCombat", "minimap", "preset", "styled", "background",
-- "backgroundOpacity", "border", "borderOpacity", "kills", "gatherer", "learn",
-- "lootFrom"), "profile" (Settings for), and the buttons by name ("forget",
-- "try", "profileHover", and on an older client "tab1".."tab3")
-- (for tests and diagnosis).
function Options.Controls()
	return controls, buttons
end

-- How tall each page's content is, and the room the inset has for it (for tests).
function Options.Layout()
	local used = {}
	for i, page in ipairs(pages) do
		used[i] = -page.y
	end
	return used, HEIGHT - INSET_TOP - INSET_BOTTOM
end

-- Every row (for tests: names, tooltips, dimming).
function Options.Rows()
	return rows, learnedRows
end

function Options.PortraitCoords()
	return PORTRAIT_COORDS
end

-- The lines of text the window writes itself (for tests and diagnosis).
function Options.Texts()
	return texts
end
