-- SPDX-License-Identifier: MIT
-- TipTrail: tooltips follow the mouse cursor instead of sitting in the corner of
-- the screen, in the look you pick; and, with the Gatherer preset, they say what
-- a creature skins for, or what a fishing pool, vein or herb gives, learned from
-- your own loot.
--
-- Core: namespace, saved settings, events, the minimap button, the slash command.
--   Follow.lua    takes over the tooltips the game puts in its corner and moves
--                 them with the cursor
--   Look.lua      the tooltip's background and border colors, and the presets
--   Learn.lua     notes what your skinning, fishing, mining and herb gathering
--                 give you, and the creatures you kill and what their corpses
--                 hold, in saved data no update or reset clears
--   Gatherer.lua  the lines under creatures, pools, veins and herbs: kills and
--                 drops, and what gathering gives
--   Options.lua   the settings window

local ADDON_NAME, ns = ...

ns.name = ADDON_NAME
ns.title = "TipTrail"
ns.version = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version")) or "dev"
ns.BUTTON_NAME = "TipTrailMinimapButton"

local PREFIX = "|cffffd100TipTrail|r: "

-- ---------------------------------------------------------------------------
-- Utilities
-- ---------------------------------------------------------------------------

function ns.Print(msg)
	print(PREFIX .. tostring(msg))
end

-- Text from elsewhere, made safe to show in chat ("|" starts the game's codes).
local function Echo(text)
	return (string.gsub(tostring(text), "|", "||"))
end
ns.Echo = Echo

local saidError = false
function ns.LogError(where, err)
	local db = ns.db
	if not db then
		return
	end
	local errors = db.errors
	errors[#errors + 1] = { time = time(), version = ns.version, where = tostring(where), message = tostring(err) }
	while #errors > 20 do
		table.remove(errors, 1)
	end
	-- The game shows addon errors only when its "Lua errors" option is on, so
	-- the first one each session is said in chat.
	if not saidError then
		saidError = true
		print(PREFIX .. "ran into an error (" .. Echo(where) .. "): " .. Echo(string.sub(tostring(err), 1, 160))
			.. " |cffffd100/trail debug|r shows more.")
	end
end

-- Runs fn; a failure is logged and handed to the game's error handler, never rethrown.
function ns.Safe(where, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		pcall(ns.LogError, where, err)
		local handler = geterrorhandler and geterrorhandler()
		if handler then
			pcall(handler, err)
		end
	end
	return ok
end

-- For code that runs many times a second (every frame, every tooltip): each
-- distinct error is logged once per session, and only the first one is handed
-- to the game's error handler.
local reported = {}
function ns.ReportOnce(where, err)
	local message = tostring(err)
	if reported[message] then
		return
	end
	reported[message] = true
	pcall(ns.LogError, where, message)
	if not reported.handed then
		reported.handed = true
		local handler = geterrorhandler and geterrorhandler()
		if handler then
			pcall(handler, message)
		end
	end
end

-- The game hides some values from addons ("secret values", mostly in combat and
-- in instances): they may be passed on but not compared, added or tested.
local function IsSecret(value)
	return issecretvalue ~= nil and issecretvalue(value) == true
end
ns.IsSecret = IsSecret

-- A number that can be used, or nil (missing, secret, NaN).
function ns.Plain(value)
	if type(value) ~= "number" or IsSecret(value) or value ~= value then
		return nil
	end
	return value
end

-- A string that can be used, or nil.
function ns.Text(value)
	if type(value) ~= "string" or IsSecret(value) then
		return nil
	end
	return value
end

-- A yes or no that can be used; nil when it is secret or not a boolean.
function ns.Known(value)
	if IsSecret(value) or type(value) ~= "boolean" then
		return nil
	end
	return value
end

-- Calls a game function; nil if it is missing or fails.
function ns.Call(fn, ...)
	if type(fn) ~= "function" then
		return nil
	end
	local result = { pcall(fn, ...) }
	if not result[1] then
		return nil
	end
	return unpack(result, 2, table.maxn(result))
end

-- The game's atlas (a named piece of its art), or nil when this client lacks it.
function ns.AtlasInfo(name)
	local get = C_Texture and C_Texture.GetAtlasInfo
	local info = ns.Call(get, name)
	if type(info) == "table" then
		return info
	end
	return nil
end

-- A number that is not NaN or infinite.
local function Finite(value)
	return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end
ns.Finite = Finite

-- ---------------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------------

local frame = CreateFrame("Frame")
local handlers = {}

function ns.On(event, fn)
	local list = handlers[event]
	if not list then
		list = {}
		handlers[event] = list
		if not pcall(frame.RegisterEvent, frame, event) then
			pcall(ns.LogError, "register", event)
		end
	end
	list[#list + 1] = fn
end

frame:SetScript("OnEvent", function(_, event, ...)
	local list = handlers[event]
	if list then
		for i = 1, #list do
			ns.Safe(event, list[i], ...)
		end
	end
end)

-- ---------------------------------------------------------------------------
-- Saved data
-- ---------------------------------------------------------------------------
-- TipTrailDB (account-wide). Its name never changes: every later version reads
-- the same table, so nothing anyone has set or learned is lost by an update.
--   settings       how tooltips follow (enabled, mode, side, flip, distance,
--                  scope, inCombat), how they look (preset, styled,
--                  background, border), the lines under creatures and objects
--                  (gatherer, kills), learning (learn) and whose numbers they
--                  show (lootFrom)
--   learned        what your loot was on all your characters: see Learn.lua.
--                  Never cleared by an update or by /trail reset; only by
--                  "Forget" (in the window, or /trail forget yes).
--   minimap        the minimap button: angle (degrees round the minimap), hide
--   characters     ["Name - Realm"] = { own, settings, minimap, learned }: a
--                  character's own settings (see "Settings for all characters,
--                  or this character only" below) and what it learned itself
--   welcomed       the one-time chat line has been shown
--   leatrixWarned  the note about Leatrix Plus has been shown (cleared when
--                  Leatrix Plus no longer moves tooltips, so it can come back)
--   schema         the layout of this table (1)
--   errors         the last few errors, for diagnosis (/trail debug)
--
-- Keys this version does not know are left alone (a later version's, after
-- going back to this one), never removed.

ns.DEFAULTS = {
	enabled = true, -- move the tooltips at all
	mode = "stick", -- how the tooltip follows: one of ns.CHOICES.mode
	side = "BOTTOMRIGHT", -- where it sits, seen from the cursor: one of ns.CHOICES.side
	flip = true, -- go to the other side of the cursor rather than off the screen
	distance = 24, -- from the cursor's tip to the tooltip, ns.LIMITS.distance
	scope = "all", -- which tooltips: one of ns.CHOICES.scope
	inCombat = true, -- keep following during combat
	preset = "default", -- the preset the settings below match, or "custom": one of ns.CHOICES.preset
	styled = false, -- own colors (false: the game's own look)
	background = { 0.02, 0.02, 0.03, 0.92 }, -- red, green, blue, opacity (0 to 1)
	border = { 0.4, 0.4, 0.42, 1 },
	gatherer = false, -- the lines under creatures, pools, veins and herbs: what gathering gives
	kills = true, -- the lines under creatures: how often killed, and the three most common drops
	learn = true, -- note what your kills, skinning, fishing, mining and herbs give you
	lootFrom = "all", -- whose numbers the lines show: one of ns.CHOICES.lootFrom
}
local COLOR_KEYS = { background = true, border = true }

ns.LIMITS = { distance = { 0, 80 } }

-- The words a choice can take, with labels for chat and for the settings
-- window's dropdowns (short, so they fit).
ns.CHOICES = {
	-- How the tooltip follows the cursor.
	--   stick  moves with the cursor, every frame
	--   glide  trails smoothly behind the cursor and catches up when it stops
	--   stay   opens beside the cursor and stays where it opened
	mode = {
		words = { "stick", "glide", "stay" },
		labels = { stick = "Stick to the cursor", glide = "Glide after the cursor", stay = "Stay where it opened" },
		short = { stick = "Stick", glide = "Glide", stay = "Stay" },
		notes = {
			stick = "moves with the cursor, no delay",
			glide = "trails a little behind, smoothly",
			stay = "opens by the cursor, then holds still",
		},
	},
	-- Where the tooltip sits, seen from the cursor's tip. In the order of the
	-- 3 x 3 picker in the settings window (the middle is the cursor).
	side = {
		words = { "TOPLEFT", "TOP", "TOPRIGHT", "LEFT", "RIGHT", "BOTTOMLEFT", "BOTTOM", "BOTTOMRIGHT" },
		labels = {
			TOPLEFT = "above, to the left", TOP = "above", TOPRIGHT = "above, to the right",
			LEFT = "to the left", RIGHT = "to the right",
			BOTTOMLEFT = "below, to the left", BOTTOM = "below", BOTTOMRIGHT = "below, to the right",
		},
	},
	-- Which tooltips follow.
	--   all    every tooltip the game would put in its corner: the world, unit
	--          frames, the minimap, bars and the rest
	--   world  only things in the world: players, creatures, objects
	scope = {
		words = { "all", "world" },
		labels = { all = "Every tooltip that would sit in the corner", world = "Only things in the world (players, creatures, objects)" },
		short = { all = "Every corner tooltip", world = "Only the world" },
	},
	-- Whose numbers the kill and gatherer lines show.
	--   all        what all your characters learned
	--   character  what this character learned itself
	lootFrom = {
		words = { "all", "character" },
		labels = { all = "All characters", character = "This character" },
	},
	-- The presets (Look.lua), and "custom" for settings that match none of them.
	preset = {
		words = { "default", "gatherer", "dark", "glass", "custom" },
		labels = { default = "Default", gatherer = "Gatherer", dark = "Dark", glass = "Glass", custom = "Custom" },
		notes = {
			default = "the game's own look, nothing added",
			gatherer = "what creatures skin for and what pools, veins and herbs give, on an earthy tint",
			dark = "near-black and solid",
			glass = "dark and see-through",
			custom = "your own mix",
		},
	},
}

function ns.IsChoice(key, value)
	local choice = ns.CHOICES[key]
	return choice ~= nil and type(value) == "string" and choice.labels[value] ~= nil
end

function ns.Label(key, value)
	local choice = ns.CHOICES[key]
	return choice and choice.labels[value] or tostring(value)
end

function ns.ShortLabel(key, value)
	local choice = ns.CHOICES[key]
	return choice and ((choice.short and choice.short[value]) or choice.labels[value]) or tostring(value)
end

local SCHEMA = 1
local DEFAULT_ANGLE = 145 -- the button's place on the minimap's ring, in degrees (dragging it saves another)

local function CopyColor(color)
	return { color[1], color[2], color[3], color[4] }
end
ns.CopyColor = CopyColor

-- A color of four numbers from 0 to 1, or nil.
local function CleanColor(value)
	if type(value) ~= "table" then
		return nil
	end
	local out = {}
	for i = 1, 4 do
		local c = value[i]
		if not Finite(c) then
			return nil
		end
		out[i] = math.max(0, math.min(1, c))
	end
	return out
end

-- The keys of one set of settings: the shared ones at the top of TipTrailDB,
-- or a character's own in TipTrailDB.characters.
local PROFILE_KEYS = { "settings", "minimap" }

-- One set of settings made sound: every setting there, of the right kind,
-- one of its choices, within its limits; the minimap button's place.
local function RepairProfile(p)
	for _, key in ipairs(PROFILE_KEYS) do
		if type(p[key]) ~= "table" then
			p[key] = {}
		end
	end
	local s = p.settings
	for key in pairs(s) do
		if ns.DEFAULTS[key] == nil then
			s[key] = nil
		end
	end
	for key, default in pairs(ns.DEFAULTS) do
		if COLOR_KEYS[key] then
			s[key] = CleanColor(s[key]) or CopyColor(default)
		elseif type(s[key]) ~= type(default) then
			s[key] = default
		end
	end
	for key in pairs(ns.CHOICES) do
		if not ns.IsChoice(key, s[key]) then
			s[key] = ns.DEFAULTS[key]
		end
	end
	local limit = ns.LIMITS.distance
	if not Finite(s.distance) then
		s.distance = ns.DEFAULTS.distance
	end
	s.distance = math.max(limit[1], math.min(limit[2], math.floor(s.distance + 0.5)))
	if not Finite(p.minimap.angle) then
		p.minimap.angle = DEFAULT_ANGLE
	end
	p.minimap.hide = p.minimap.hide == true
	-- The preset is whichever one the settings match (they may have been changed by hand).
	s.preset = ns.Look.MatchPreset(s)
end

-- A copy of a saved value, tables and all (a character's own settings start as
-- a copy of the shared ones, and must not share tables with them: the colors).
local function Copy(value)
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in pairs(value) do
		out[k] = Copy(v)
	end
	return out
end

local function CopyProfile(from, to)
	for _, key in ipairs(PROFILE_KEYS) do
		to[key] = Copy(from[key])
	end
end

-- The characters' entries, named "Name - Realm", each with
--   own       true while that character uses its own settings
--   settings, minimap   its own (kept when it goes back to the shared ones)
--   learned   what it learned itself (Learn.lua)
-- Keys this version does not know are left alone.
local function RepairCharacters(db)
	if type(db.characters) ~= "table" then
		db.characters = {}
	end
	local characters = db.characters
	for name, entry in pairs(characters) do
		if type(name) ~= "string" or name == "" or type(entry) ~= "table" then
			characters[name] = nil
		else
			entry.own = entry.own == true or nil
			if type(entry.settings) == "table" or entry.own then
				-- Its own settings: in use, or kept. Own, but lost (a damaged
				-- file): it starts again from the shared ones.
				if type(entry.settings) ~= "table" then
					CopyProfile(db, entry)
				end
				RepairProfile(entry)
			else
				entry.minimap = nil
			end
			if next(entry) == nil then
				characters[name] = nil
			end
		end
	end
end

local function InitDB()
	if type(TipTrailDB) ~= "table" then
		TipTrailDB = {}
	end
	local db = TipTrailDB
	if type(db.errors) ~= "table" then
		db.errors = {}
	end
	db.welcomed = db.welcomed == true or nil
	db.leatrixWarned = db.leatrixWarned == true or nil
	db.schema = SCHEMA
	ns.db = db
	RepairProfile(db)
	RepairCharacters(db)
	-- What was learned: repaired entry by entry, never cleared (Learn.lua).
	ns.Learn.Init(db)
	ns.UseProfile()
end

-- ---------------------------------------------------------------------------
-- Settings for all characters, or this character only
-- ---------------------------------------------------------------------------
-- The settings at the top of TipTrailDB (settings, minimap) are shared by
-- every character on the account. A character can have its own instead, in
-- TipTrailDB.characters["Name - Realm"]. The first time it takes them, they
-- start as a copy of the shared ones, so nothing changes on screen until
-- something is changed; going back to the shared ones keeps its own for next
-- time. ns.profile is the set in use (TipTrailDB itself, or the character's
-- entry), and ns.settings its settings. (What was learned is kept for all
-- characters and for each one apart, whichever settings are in use: see
-- Learn.lua.)

-- This character's name and realm ("Name - Realm"), or nil while the game has
-- not said them yet.
local function CharacterKey()
	local name = ns.Text(ns.Call(UnitName, "player"))
	local realm = ns.Text(ns.Call(GetRealmName))
	if not name or name == "" or not realm or realm == "" then
		return nil
	end
	return name .. " - " .. realm
end

-- Points ns.profile and ns.settings at the settings in use, the minimap button
-- at its place in them, and learning at this character's own numbers.
function ns.UseProfile()
	local db = ns.db
	local known = ns.character
	ns.character = ns.character or CharacterKey()
	local entry = ns.character and db.characters[ns.character]
	if ns.character and not known then
		if not entry then
			entry = {}
			db.characters[ns.character] = entry
		end
		ns.Learn.UseCharacter(entry)
	end
	if entry and entry.own and type(entry.settings) == "table" then
		ns.profile = entry
	else
		ns.profile = db
	end
	ns.settings = ns.profile.settings
	local button = ns.button
	if button then
		button.settings = ns.profile.minimap
		ns.MinimapButton.Place(button)
		ns.MinimapButton.SetShown(button, not ns.profile.minimap.hide)
	end
end

-- Whether this character uses its own settings.
function ns.OwnSettings()
	return ns.profile ~= nil and ns.profile ~= ns.db
end

-- How many characters have their own settings in use (for /trail debug).
function ns.CountOwnSettings()
	local n = 0
	for _, entry in pairs(ns.db.characters) do
		if entry.own then
			n = n + 1
		end
	end
	return n
end

-- One line saying what the tooltips do now, for chat and the minimap tooltip.
function ns.Describe()
	local s = ns.settings
	if not s.enabled then
		return "off: tooltips sit in the game's corner"
	end
	local text = ns.Label("mode", s.mode) .. ", " .. ns.Label("side", s.side) .. ", " .. s.distance .. " away"
	if s.flip then
		text = text .. ", flips at the screen's edges"
	end
	return text
end

-- ---------------------------------------------------------------------------
-- Settings
-- ---------------------------------------------------------------------------
-- Every change goes through here: saved, picked up at once by the tooltip
-- following now (if any), the look and the gatherer lines, and shown in the
-- settings window and on the minimap button.

-- The minimap button shows whether following is on: in color when on; grey,
-- dimmed and with a grey rim when off.
local function ShowButtonState()
	local button = ns.button
	if not button then
		return
	end
	local on = ns.settings.enabled
	if button.icon then
		button.icon:SetDesaturated(not on)
		button.icon:SetAlpha(on and 1 or 0.45)
	end
	if button.border then
		button.border:SetDesaturated(not on)
	end
end
ns.ShowButtonState = ShowButtonState

-- what: "look" for a change to the look or the gatherer lines, "learn" for
-- learning; those leave a tooltip that follows now as it is (a "stay" tooltip
-- keeps its spot).
local function Changed(what)
	ShowButtonState()
	if what ~= "look" and what ~= "learn" then
		ns.Follow.Refresh()
	end
	ns.Look.Refresh()
	ns.Options.Refresh()
end
ns.Changed = Changed

-- After a change to the look or the gatherer lines: which preset that is now.
local function LookChanged()
	ns.settings.preset = ns.Look.MatchPreset(ns.settings)
	Changed("look")
end

-- On / off settings: enabled, flip, inCombat, styled, gatherer, kills, learn.
local FLAGS = { enabled = "follow", flip = "follow", inCombat = "follow", styled = "look", gatherer = "look", kills = "learn", learn = "learn" }
function ns.SetFlag(key, value)
	if not FLAGS[key] then
		return false
	end
	ns.settings[key] = value and true or false
	if FLAGS[key] == "look" then
		LookChanged()
	else
		Changed(FLAGS[key])
	end
	return true
end

-- Choices: mode, side, scope, lootFrom. Returns false for a word that is not one of them.
function ns.SetChoice(key, word)
	if key == "preset" then
		return ns.SetPreset(word)
	end
	if key ~= "mode" and key ~= "side" and key ~= "scope" and key ~= "lootFrom" then
		return false
	end
	if not ns.IsChoice(key, word) then
		return false
	end
	ns.settings[key] = word
	Changed(key == "lootFrom" and "learn" or nil)
	return true
end

-- Settings for all characters (own false) or this character only (own true).
-- The first time a character takes its own, they start as a copy of the
-- shared ones; going back keeps its own for next time. False while the game
-- has not said the character's name.
function ns.SetOwnSettings(own)
	if not ns.character then
		ns.UseProfile()
	end
	local key = ns.character
	if not key then
		return false
	end
	local entry = ns.db.characters[key]
	if own then
		if type(entry.settings) ~= "table" then
			CopyProfile(ns.db, entry)
		end
		entry.own = true
	else
		entry.own = nil
	end
	ns.UseProfile()
	Changed()
	return true
end

function ns.SetNumber(key, value)
	local limit = ns.LIMITS[key]
	value = tonumber(value)
	if not limit or not Finite(value) then
		return false
	end
	ns.settings[key] = math.max(limit[1], math.min(limit[2], math.floor(value + 0.5)))
	Changed()
	return true
end

-- A preset's colors and gatherer lines, all at once ("custom" is not one to pick).
function ns.SetPreset(word)
	if not ns.Look.ApplyPreset(ns.settings, word) then
		return false
	end
	LookChanged()
	return true
end

-- A color ("background" or "border"): red, green, blue from 0 to 1; its opacity stays.
function ns.SetColor(which, r, g, b)
	local color = COLOR_KEYS[which] and ns.settings[which]
	if not color or not Finite(r) or not Finite(g) or not Finite(b) then
		return false
	end
	color[1], color[2], color[3] = math.max(0, math.min(1, r)), math.max(0, math.min(1, g)), math.max(0, math.min(1, b))
	LookChanged()
	return true
end

-- A color's opacity, from 0 (see-through) to 1 (solid).
function ns.SetOpacity(which, value)
	local color = COLOR_KEYS[which] and ns.settings[which]
	value = tonumber(value)
	if not color or not Finite(value) then
		return false
	end
	color[4] = math.max(0, math.min(1, value))
	LookChanged()
	return true
end

function ns.GetColor(which)
	local color = ns.settings[which]
	return color[1], color[2], color[3], color[4]
end

function ns.SetMinimapShown(shown)
	if ns.button then
		ns.MinimapButton.SetShown(ns.button, shown)
	else
		ns.profile.minimap.hide = not shown
	end
	ns.Options.Refresh()
end

-- Every setting back to how it came, and the minimap button back to its first
-- place. What was learned stays: only Forget clears that. Only the settings in
-- use: this character's own, or the shared ones.
function ns.ResetSettings()
	for key, default in pairs(ns.DEFAULTS) do
		ns.settings[key] = COLOR_KEYS[key] and CopyColor(default) or default
	end
	ns.profile.minimap.angle = DEFAULT_ANGLE
	if ns.button then
		ns.MinimapButton.Place(ns.button)
	end
	ns.SetMinimapShown(true)
	Changed()
end

-- ---------------------------------------------------------------------------
-- Leatrix Plus
-- ---------------------------------------------------------------------------
-- Leatrix Plus can move tooltips of things in the world to the cursor too
-- (Enhance tooltip > Anchor). When both try, Leatrix Plus wins for those
-- tooltips (TipTrail steps aside rather than fight over them every frame), so
-- say how to hand them over. Only its saved settings are read.

function ns.LeatrixMovesTooltips()
	local db = _G.LeaPlusDB
	if type(db) ~= "table" or db.TipModEnable ~= "On" then
		return false
	end
	local anchor = db.TooltipAnchorMenu
	return type(anchor) == "number" and anchor ~= 1
end

local function CheckLeatrix()
	if not ns.LeatrixMovesTooltips() then
		ns.db.leatrixWarned = nil -- so the note comes back if it is turned on again
		return
	end
	if ns.db.leatrixWarned then
		return
	end
	ns.db.leatrixWarned = true
	ns.Print("Leatrix Plus is also moving the tooltips of things in the world to the cursor, and for those it wins. To let TipTrail handle them, set Leatrix Plus > Interface > Enhance tooltip > Configure > Anchor to None.")
end

-- ---------------------------------------------------------------------------
-- The minimap button
-- ---------------------------------------------------------------------------

-- TipTrail's own icon, painted by tests/make_textures.py in the style of the
-- game's icons. Addon list, minimap button, window.
local MEDIA = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\"
ns.ICON = MEDIA .. "TipTrail"

-- The minimap button's ring art (the game's tracking border) does not have its
-- ring in the middle of the picture: the game's own frames put the icon 31%
-- across and 30% down it. The shared button centres the icon on the button, a
-- little below the ring's middle. So the icon goes to the ring's middle, cut
-- round like the ring's opening.
local RING_X, RING_Y = 0.3125, 0.297
local ROUND_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
ns.RING_X, ns.RING_Y = RING_X, RING_Y

local function FitIcon(button)
	local icon, border = button.icon, button.border
	local size = border and ns.Plain(border:GetWidth())
	if not icon or not size or size <= 0 then
		return
	end
	icon:ClearAllPoints()
	icon:SetPoint("CENTER", button, "TOPLEFT", size * RING_X, -size * RING_Y)
	icon:SetTexCoord(0.03, 0.97, 0.03, 0.97)
	if type(button.CreateMaskTexture) == "function" and type(icon.AddMaskTexture) == "function" then
		local mask = button:CreateMaskTexture()
		mask:SetTexture(ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		mask:SetAllPoints(icon)
		icon:AddMaskTexture(mask)
		button.iconMask = mask
	end
end

local function OnOff(value)
	return value and "|cff40ff40on|r" or "|cffff4040off|r"
end
ns.OnOff = OnOff

local function SayFollowing()
	if ns.settings.enabled then
		ns.Print("tooltips follow the cursor: " .. OnOff(true) .. " (" .. ns.Describe() .. ").")
	else
		ns.Print("tooltips follow the cursor: " .. OnOff(false) .. ". They sit in the game's corner.")
	end
end

local function CreateButton()
	ns.button = ns.MinimapButton.Create({
		name = ns.BUTTON_NAME,
		label = ns.title,
		settings = ns.profile.minimap,
		defaultAngle = DEFAULT_ANGLE,
		icon = ns.ICON,
		onClick = function(mouseButton)
			if mouseButton == "RightButton" then
				ns.SetFlag("enabled", not ns.settings.enabled)
				SayFollowing()
			else
				ns.Options.Toggle()
			end
		end,
		onTooltip = function(tooltip)
			local s = ns.settings
			tooltip:SetText(ns.title, 1, 0.82, 0)
			if s.enabled then
				tooltip:AddLine("Following: ON", 0.25, 1, 0.25)
				tooltip:AddLine(ns.Label("mode", s.mode) .. ", " .. ns.Label("side", s.side) .. ".", 1, 1, 1, true)
				if s.scope == "world" then
					tooltip:AddLine("Only things in the world follow.", 0.8, 0.8, 0.8, true)
				end
				if not s.inCombat then
					tooltip:AddLine("Not in combat.", 0.8, 0.8, 0.8, true)
				end
			else
				tooltip:AddLine("Following: OFF", 1, 0.25, 0.25)
				tooltip:AddLine("Tooltips sit in the corner.", 1, 1, 1, true)
			end
			tooltip:AddLine("Preset: " .. ns.Label("preset", s.preset), 0.8, 0.8, 0.8)
			tooltip:AddLine(" ")
			tooltip:AddLine("|cffffd100Click|r for settings", 0.8, 0.8, 0.8)
			tooltip:AddLine("|cffffd100Right-click|r to turn following " .. (s.enabled and "off" or "on"), 0.8, 0.8, 0.8)
		end,
	})
	ns.Safe("minimap button", FitIcon, ns.button)
	ShowButtonState()
end

-- ---------------------------------------------------------------------------
-- Start-up
-- ---------------------------------------------------------------------------

local started = false

local function Init()
	InitDB()
	ns.Follow.Init()
	ns.Look.Init()
	ns.Learn.Start()
	ns.Gatherer.Init()
end

ns.On("ADDON_LOADED", function(name)
	if name == ADDON_NAME then
		Init()
	end
end)

ns.On("PLAYER_LOGIN", function()
	if not ns.db then
		Init()
	elseif not ns.character then
		ns.UseProfile() -- the character's name was not known yet when the settings were read
	end
	CreateButton()
	started = true
	if not ns.character then
		-- The game had not said the character's name yet: it is asked again
		-- every 2 seconds for a minute, and its own settings and numbers
		-- taken once it answers.
		local tries = 0
		local function Ask()
			tries = tries + 1
			ns.UseProfile()
			if ns.character then
				Changed()
			elseif tries < 30 then
				C_Timer.After(2, function()
					ns.Safe("character", Ask)
				end)
			end
		end
		C_Timer.After(2, function()
			ns.Safe("character", Ask)
		end)
	end
	if not ns.db.welcomed then
		ns.db.welcomed = true
		C_Timer.After(5, function()
			ns.Print("tooltips now follow your cursor. Click the minimap button (or type |cffffd100/trail|r) to choose how, pick a look, or turn on the Gatherer preset.")
		end)
	end
	C_Timer.After(6, function()
		ns.Safe("leatrix", CheckLeatrix)
		ns.Safe("learned", ns.Learn.SayIfReadOnly)
	end)
end)

-- ---------------------------------------------------------------------------
-- Slash command
-- ---------------------------------------------------------------------------

local function Y(text)
	return "|cffffd100" .. text .. "|r"
end

local function Hex(color)
	return string.format("#%02x%02x%02x", math.floor(color[1] * 255 + 0.5), math.floor(color[2] * 255 + 0.5), math.floor(color[3] * 255 + 0.5))
end
ns.Hex = Hex

local function Percent(value)
	return math.floor(value * 100 + 0.5) .. "%"
end
ns.Percent = Percent

local function PrintHelp()
	local limit = ns.LIMITS.distance
	ns.Print("version " .. ns.version .. ". Commands (" .. Y("/trail") .. " or " .. Y("/tiptrail") .. "):")
	print("  " .. Y("/trail") .. " - the settings window (also: click the minimap button)")
	print("  " .. Y("/trail on") .. " or " .. Y("off") .. " - tooltips follow the cursor, or sit in the corner as usual")
	print("  " .. Y("/trail stick") .. ", " .. Y("glide") .. " or " .. Y("stay") .. " - how it follows")
	print("  " .. Y("/trail side <where>") .. " - where it sits: topleft, top, topright, left, right, bottomleft, bottom, bottomright")
	print("  " .. Y("/trail flip on") .. " or " .. Y("off") .. " - go to the other side of the cursor near the screen's edges")
	print("  " .. Y("/trail distance <" .. limit[1] .. " to " .. limit[2] .. ">") .. " - how far from the cursor")
	print("  " .. Y("/trail only all") .. " or " .. Y("world") .. " - every corner tooltip, or only things in the world")
	print("  " .. Y("/trail combat on") .. " or " .. Y("off") .. " - keep following during combat")
	print("  " .. Y("/trail preset <name>") .. " - default, gatherer, dark or glass")
	print("  " .. Y("/trail look on") .. " or " .. Y("off") .. " - your own colors, or the game's")
	print("  " .. Y("/trail background #rrggbb") .. ", " .. Y("/trail background opacity <0 to 100>") .. " - the background's color and opacity")
	print("  " .. Y("/trail border #rrggbb") .. ", " .. Y("/trail border opacity <0 to 100>") .. " - the border's")
	print("  " .. Y("/trail kills on") .. " or " .. Y("off") .. " - under a creature's tooltip, how often you killed it and its three most common drops")
	print("  " .. Y("/trail gatherer on") .. " or " .. Y("off") .. " - what creatures skin for and what pools, veins and herbs give, under their tooltips")
	print("  " .. Y("/trail learn on") .. " or " .. Y("off") .. " - note what your kills, skinning, fishing, mining and herbs give you")
	print("  " .. Y("/trail numbers all") .. " or " .. Y("character") .. " - the lines show what all your characters learned, or this one alone")
	print("  " .. Y("/trail learned") .. " - what has been learned so far; " .. Y("/trail forget") .. " clears it")
	print("  " .. Y("/trail profile all") .. " or " .. Y("character") .. " - settings shared by all your characters, or this character's own")
	print("  " .. Y("/trail minimap on") .. " or " .. Y("off") .. " - show or hide the minimap button")
	print("  " .. Y("/trail status") .. " - the current settings; " .. Y("/trail debug") .. " - what to send when something is wrong")
	print("  " .. Y("/trail reset") .. " - every setting back to how it came (what was learned stays)")
end

-- Whose settings are in use, in one line.
local function ProfileLine()
	if ns.OwnSettings() then
		return "Settings: this character's own (" .. Echo(ns.character) .. ")."
	end
	return "Settings: shared by all characters."
end

-- /trail profile and /trail numbers: the words for "all characters" and "this character".
local WHOSE_WORDS = {
	all = "all", allcharacters = "all", shared = "all", account = "all", everyone = "all",
	character = "character", thischaracter = "character", char = "character", me = "character", own = "character", mine = "character",
}
local function ReadWhose(text)
	return WHOSE_WORDS[string.lower(string.gsub(text or "", "[%s%-_]", ""))]
end

local function HandleProfile(rest)
	local word = ReadWhose(rest)
	if not word then
		ns.Print(ProfileLine() .. " Use " .. Y("/trail profile character") .. " to give this character its own, or "
			.. Y("/trail profile all") .. " to share them with all your characters.")
		return
	end
	local had = ns.OwnSettings()
	if not ns.SetOwnSettings(word == "character") then
		ns.Print("the game has not said this character's name yet. Try again in a moment.")
		return
	end
	if word == "character" then
		ns.Print("this character (" .. Echo(ns.character) .. ") has its own settings" .. (had and "" or ", starting from the shared ones")
			.. ". Changes now leave your other characters alone; " .. Y("/trail profile all") .. " goes back to the shared ones.")
	else
		ns.Print("this character uses the settings shared by all characters" .. (had and (". Its own are kept for "
			.. Y("/trail profile character") .. ".") or "."))
	end
end

local function PrintStatus()
	local s = ns.settings
	ns.Print("version " .. ns.version .. ". Following: " .. OnOff(s.enabled) .. ".")
	print("  How: " .. ns.Label("mode", s.mode) .. " (" .. ns.CHOICES.mode.notes[s.mode] .. ")")
	print("  Where: " .. ns.Label("side", s.side) .. ", " .. s.distance .. " from the cursor; flips at the screen's edges: " .. OnOff(s.flip))
	print("  Which: " .. ns.Label("scope", s.scope) .. "; in combat too: " .. OnOff(s.inCombat))
	print("  Preset: " .. ns.Label("preset", s.preset) .. ". Own colors: " .. OnOff(s.styled)
		.. (s.styled and (" (background " .. Hex(s.background) .. " at " .. Percent(s.background[4]) .. ", border " .. Hex(s.border)
			.. " at " .. Percent(s.border[4]) .. ")") or ""))
	print("  Kill lines: " .. OnOff(s.kills) .. "; gatherer lines: " .. OnOff(s.gatherer) .. "; learning from your loot: " .. OnOff(s.learn)
		.. "; numbers from " .. ns.Learn.ShownWhose() .. ". " .. ns.Learn.Summary())
	print("  " .. ProfileLine() .. " (" .. Y("/trail profile") .. ")")
	print("  Minimap button: " .. OnOff(not ns.profile.minimap.hide))
	if ns.LeatrixMovesTooltips() then
		print("  |cffff8020Leatrix Plus is moving world tooltips too; for those it wins.|r")
	end
end

local function PrintDebug()
	local s = ns.settings
	ns.Print("debug, version " .. ns.version .. ". Following " .. OnOff(s.enabled) .. ", now " .. ns.Follow.Count()
		.. " following; world hook " .. OnOff(ns.Follow.HasWorldHook()) .. "; in combat " .. OnOff(InCombatLockdown() == true) .. ".")
	print(string.format("  %s Character: %s; %d with their own settings.", ProfileLine(), Echo(ns.character or "not known yet"),
		ns.CountOwnSettings()))
	print("  Look: " .. Echo(ns.Look.DebugLine()))
	print("  Gatherer: " .. Echo(ns.Gatherer.DebugLine()))
	for _, line in ipairs(ns.Learn.DebugLines()) do
		print("  " .. Echo(line))
	end
	local errors = ns.db.errors
	if #errors == 0 then
		print("  No errors logged.")
	else
		print("  Errors logged: " .. #errors .. ". The last ones:")
		for i = math.max(1, #errors - 2), #errors do
			local e = errors[i]
			print("    " .. Echo(e.where) .. ": " .. Echo(string.sub(tostring(e.message), 1, 200)))
		end
	end
end

-- What may be typed after /trail side.
local SIDE_WORDS = {
	topleft = "TOPLEFT", tl = "TOPLEFT", top = "TOP", t = "TOP", above = "TOP", up = "TOP",
	topright = "TOPRIGHT", tr = "TOPRIGHT", left = "LEFT", l = "LEFT", right = "RIGHT", r = "RIGHT",
	bottomleft = "BOTTOMLEFT", bl = "BOTTOMLEFT", bottom = "BOTTOM", b = "BOTTOM", below = "BOTTOM", down = "BOTTOM",
	bottomright = "BOTTOMRIGHT", br = "BOTTOMRIGHT",
}

-- "on" / "off" (and a few other ways to say it) as true / false; nil for anything else.
local function ReadOnOff(text)
	text = string.lower(text or "")
	if text == "on" or text == "yes" or text == "1" then
		return true
	elseif text == "off" or text == "no" or text == "0" then
		return false
	end
	return nil
end

-- "#rrggbb" (or "rrggbb") as red, green, blue from 0 to 1; nil for anything else.
local function ReadHex(text)
	local r, g, b = string.match(string.lower(text or ""), "^#?(%x%x)(%x%x)(%x%x)$")
	if not r then
		return nil
	end
	return tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255
end

-- /trail background ... and /trail border ...
local function HandleColor(which, rest)
	local label = which == "background" and "background" or "border"
	local word, value = string.match(string.lower(rest), "^(%S*)%s*(.-)$")
	if word == "opacity" or word == "alpha" then
		local n = tonumber(value)
		if not n or n < 0 or n > 100 then
			ns.Print("the " .. label .. "'s opacity is " .. Percent(ns.settings[which][4]) .. ". Give a number from 0 (see-through) to 100 (solid): "
				.. Y("/trail " .. which .. " opacity 80") .. ".")
			return
		end
		ns.SetOpacity(which, n / 100)
	else
		local r, g, b = ReadHex(rest)
		if not r then
			ns.Print("the " .. label .. " is " .. Hex(ns.settings[which]) .. ". Give a color as " .. Y("/trail " .. which .. " #1a1a1a")
				.. ", or its opacity as " .. Y("/trail " .. which .. " opacity 80") .. ".")
			return
		end
		ns.SetColor(which, r, g, b)
	end
	local s = ns.settings
	ns.Print(label .. ": " .. Hex(s[which]) .. " at " .. Percent(s[which][4]) .. "."
		.. (s.styled and "" or " Own colors are off, so the game's look shows: " .. Y("/trail look on") .. " uses yours."))
end

local function HandleSlash(msg)
	if not ns.db or not started then
		return
	end
	msg = strtrim(msg or "")
	local command, rest = string.match(msg, "^(%S*)%s*(.-)$")
	command = string.lower(command)

	if command == "" or command == "options" or command == "config" or command == "settings" then
		ns.Options.Toggle()
	elseif command == "help" or command == "?" then
		PrintHelp()
	elseif command == "status" then
		PrintStatus()
	elseif command == "debug" then
		PrintDebug()
	elseif command == "on" or command == "off" then
		ns.SetFlag("enabled", command == "on")
		SayFollowing()
	elseif ns.IsChoice("mode", command) or command == "mode" then
		local mode = (command == "mode") and string.lower(rest) or command
		if not ns.SetChoice("mode", mode) then
			ns.Print("it is set to " .. ns.Label("mode", ns.settings.mode) .. ". Use " .. Y("/trail stick") .. ", " .. Y("glide") .. " or " .. Y("stay") .. ".")
			return
		end
		ns.Print(ns.Label("mode", mode) .. ": " .. ns.CHOICES.mode.notes[mode] .. ".")
	elseif command == "side" or command == "where" then
		local side = SIDE_WORDS[string.lower(string.gsub(rest, "[%s%-_,]", ""))]
		if not side then
			ns.Print("it sits " .. ns.Label("side", ns.settings.side) .. ". Use " .. Y("/trail side") .. " topleft, top, topright, left, right, bottomleft, bottom or bottomright.")
			return
		end
		ns.SetChoice("side", side)
		ns.Print("tooltips sit " .. ns.Label("side", side) .. " of the cursor.")
	elseif command == "flip" then
		local value = ReadOnOff(rest)
		if value == nil then
			ns.Print("flipping at the screen's edges is " .. OnOff(ns.settings.flip) .. ". Use " .. Y("/trail flip on") .. " or " .. Y("off") .. ".")
			return
		end
		ns.SetFlag("flip", value)
		ns.Print("flips at the screen's edges: " .. OnOff(ns.settings.flip) .. ".")
	elseif command == "distance" or command == "gap" then
		local limit = ns.LIMITS.distance
		local value = tonumber(rest)
		if not value or value < limit[1] or value > limit[2] then
			ns.Print("the distance is " .. ns.settings.distance .. ". Give a number from " .. limit[1] .. " to " .. limit[2] .. ".")
			return
		end
		ns.SetNumber("distance", value)
		ns.Print("distance from the cursor: " .. ns.settings.distance .. ".")
	elseif command == "only" or command == "scope" or command == "which" then
		local scope = string.lower(rest)
		if scope == "every" or scope == "everything" then
			scope = "all"
		end
		if not ns.SetChoice("scope", scope) then
			ns.Print("following: " .. ns.Label("scope", ns.settings.scope) .. ". Use " .. Y("/trail only all") .. " or " .. Y("/trail only world") .. ".")
			return
		end
		ns.Print("following: " .. ns.Label("scope", scope) .. ".")
	elseif command == "combat" then
		local value = ReadOnOff(rest)
		if value == nil then
			ns.Print("following in combat is " .. OnOff(ns.settings.inCombat) .. ". Use " .. Y("/trail combat on") .. " or " .. Y("off") .. ".")
			return
		end
		ns.SetFlag("inCombat", value)
		ns.Print("following in combat: " .. OnOff(ns.settings.inCombat) .. (value and "." or ". In combat, tooltips sit in the corner."))
	elseif command == "preset" then
		local word = string.lower(rest)
		if not ns.SetPreset(word) then -- "custom" is not one to pick
			ns.Print("the preset is " .. ns.Label("preset", ns.settings.preset) .. ". Use " .. Y("/trail preset") .. " default, gatherer, dark or glass.")
			return
		end
		ns.Print("preset: " .. ns.Label("preset", word) .. " (" .. ns.CHOICES.preset.notes[word] .. ").")
	elseif command == "look" or command == "colors" or command == "colours" then
		local value = ReadOnOff(rest)
		if value == nil then
			ns.Print("own colors are " .. OnOff(ns.settings.styled) .. ". Use " .. Y("/trail look on") .. " (your colors) or " .. Y("off") .. " (the game's).")
			return
		end
		ns.SetFlag("styled", value)
		ns.Print("own colors: " .. OnOff(value) .. (value and "." or ". Tooltips have the game's own look."))
	elseif command == "background" or command == "bg" then
		HandleColor("background", rest)
	elseif command == "border" then
		HandleColor("border", rest)
	elseif command == "gatherer" or command == "gather" then
		local value = ReadOnOff(rest)
		if value == nil then
			ns.Print("the gatherer lines are " .. OnOff(ns.settings.gatherer) .. ". Use " .. Y("/trail gatherer on") .. " or " .. Y("off") .. ".")
			return
		end
		ns.SetFlag("gatherer", value)
		ns.Print("gatherer lines: " .. OnOff(value) .. (value and (". " .. ns.Learn.Summary()) or "."))
	elseif command == "learn" then
		local value = ReadOnOff(rest)
		if value == nil then
			ns.Print("learning from your loot is " .. OnOff(ns.settings.learn) .. ". Use " .. Y("/trail learn on") .. " or " .. Y("off") .. ".")
			return
		end
		ns.SetFlag("learn", value)
		ns.Print("learning from your loot: " .. OnOff(value) .. (value and "." or ". What was learned so far is kept."))
	elseif command == "kills" or command == "kill" then
		local value = ReadOnOff(rest)
		if value == nil then
			ns.Print("the kill lines are " .. OnOff(ns.settings.kills) .. ". Use " .. Y("/trail kills on") .. " or " .. Y("off") .. ".")
			return
		end
		ns.SetFlag("kills", value)
		ns.Print("kill lines: " .. OnOff(value) .. (value and ". Point at a creature you have killed to see them." or "."))
	elseif command == "numbers" or command == "from" then
		local word = ReadWhose(rest)
		if not word then
			ns.Print("the lines show what " .. ns.Learn.ShownWhose() .. " learned. Use " .. Y("/trail numbers all") .. " or "
				.. Y("/trail numbers character") .. ".")
			return
		end
		ns.SetChoice("lootFrom", word)
		ns.Print("the lines show what " .. ns.Learn.ShownWhose() .. " learned. " .. ns.Learn.Summary())
	elseif command == "profile" or command == "profiles" then
		HandleProfile(rest)
	elseif command == "learned" then
		ns.Print(ns.Learn.Summary())
	elseif command == "forget" then
		local mine = ns.settings.lootFrom == "character"
		if string.lower(rest) ~= "yes" then
			ns.Print(ns.Learn.Summary() .. (mine and " To forget what this character learned (all characters' numbers stay; it cannot be undone), type "
				or " To forget all of it, on every character (it cannot be undone), type ") .. Y("/trail forget yes") .. ".")
			return
		end
		local cleared, newer = ns.Learn.Forget()
		if newer then
			ns.Print((cleared and "the rest is forgotten, but what " or "what ") .. "was learned was saved by a newer TipTrail, so this version leaves it alone. Update TipTrail to change it.")
		else
			ns.Print((mine and "what this character learned is forgotten (all characters' numbers stay)."
				or "everything learned is forgotten, on every character.") .. " Learning starts again from your next loot.")
		end
	elseif command == "minimap" then
		local value = ReadOnOff(rest)
		if value == nil then
			ns.Print("the minimap button is " .. OnOff(not ns.profile.minimap.hide) .. ". Use " .. Y("/trail minimap on") .. " or " .. Y("off") .. ".")
			return
		end
		ns.SetMinimapShown(value)
		ns.Print("minimap button: " .. OnOff(value) .. (value and "." or ". " .. Y("/trail") .. " still opens the settings."))
	elseif command == "reset" then
		ns.ResetSettings()
		ns.Print("every setting is back to how it came: " .. ns.Describe() .. ". What was learned is kept."
			.. (ns.OwnSettings() and " (This character's own settings; the shared ones are as they were.)" or ""))
	else
		ns.Print("unknown command \"" .. Echo(command) .. "\".")
		PrintHelp()
	end
end

SLASH_TIPTRAIL1 = "/trail"
SLASH_TIPTRAIL2 = "/tiptrail"
SlashCmdList["TIPTRAIL"] = function(msg)
	ns.Safe("slash", HandleSlash, msg)
end
