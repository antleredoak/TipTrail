-- SPDX-License-Identifier: MIT
-- TipTrail
-- The lines under things in the world, from your own loot (Learn.lua):
--
-- The kill lines ("Show kills and drops"): under a creature you or your group
-- killed, how often, and the three items its corpses held most often, out of
-- the corpses you looted. Each item's name and its share in the item's
-- quality color (grey, white, green, blue, purple):
--
--   Kills                    42, 35 looted
--     Linen Cloth                 38%
--     Torn Wolf Pelt              31%
--     Gnarled Short Staff          3%
--
-- The gatherer lines (the Gatherer preset, or "Show gatherer lines" on its
-- own): under a creature's tooltip, what it skins for; under a fishing pool's,
-- what it gives; under a vein's or an herb's, the same. Each with how often,
-- the three most common only, in the same colors:
--
--   Skinning                 23 skins
--     Light Leather               72%
--     Light Hide                  18%
--     Ruined Leather Scraps       13%
--
-- A beast not skinned yet shows what similar creatures gave (same creature
-- type, a level or two either side) when there are some, or "not skinned yet".
--
-- The lines are added through the game's tooltip data processor (a post-call
-- for units and for world objects): after the game has written its own lines,
-- before it shows the tooltip. Nothing else of the tooltip is touched. When
-- the game hides who a creature is (some instances), nothing is added.

local _, ns = ...

local Gatherer = {}
ns.Gatherer = Gatherer

local TOP = 3 -- items shown
local BEAST = 1 -- the creature type the game gives beasts (UnitCreatureType's second answer)
local TITLE = { skin = "Skinning", fish = "Fishing", mine = "Mining", herb = "Herbalism", drop = "Kills" }
local COUNT = {
	skin = { "skin", "skins" }, fish = { "catch", "catches" },
	mine = { "time mined", "times mined" }, herb = { "time picked", "times picked" },
}

local hooked = "none" -- how the lines are added: "processor", "world cursor" (an older client) or "none"
local added = 0 -- tooltips given lines (for /trail debug)
local lastObject -- what the last world object's tooltip said: { name, entry, guid }

-- ---------------------------------------------------------------------------
-- The lines
-- ---------------------------------------------------------------------------

local function Share(times, n)
	local p = times / n * 100
	if p > 0 and p < 1 then
		return "<1%"
	end
	return math.floor(p + 0.5) .. "%"
end

-- The most common items first (then by item ID, so the order is steady).
local function Top(view)
	local list = {}
	for id, times in pairs(view.items) do
		list[#list + 1] = { id = id, times = times }
	end
	table.sort(list, function(a, b)
		if a.times ~= b.times then
			return a.times > b.times
		end
		return a.id < b.id
	end)
	while #list > TOP do
		table.remove(list)
	end
	return list
end
Gatherer.Top = Top

local function QualityColor(quality)
	local r, g, b = ns.Call(C_Item and C_Item.GetItemQualityColor, quality)
	r, g, b = ns.Plain(r), ns.Plain(g), ns.Plain(b)
	if r and g and b then
		return r, g, b
	end
	return 1, 1, 1
end

-- An item's name and icon as learned (or as the view names it: the window's
-- sample), or the game's, or its ID.
local function ItemText(id, view)
	local info = (view.names and view.names[id]) or ns.Learn.Item(id) or {}
	local name = info.name or ns.Text(ns.Call(C_Item and C_Item.GetItemNameByID, id)) or ("item " .. id)
	local icon = info.icon or ns.Plain(ns.Call(C_Item and C_Item.GetItemIconByID, id))
	if icon then
		name = "|T" .. tostring(icon) .. ":14:14|t " .. name
	end
	return name, info.quality
end

-- The lines for a view (Learn.ForMob / ForObject / ForKills), or the "not
-- skinned yet" line. The items' names and shares are in the item's quality
-- color (white when the quality is not known).
function Gatherer.Lines(view)
	local lines = {}
	if not view then
		lines[1] = { left = TITLE.skin, right = "not skinned yet", lr = 1, lg = 0.82, lb = 0, rr = 0.6, rg = 0.6, rb = 0.6 }
		return lines
	end
	local count
	if view.kind == "drop" then
		count = tostring(view.k) .. ", " .. (view.n > 0 and (view.n .. " looted") or "none looted")
	else
		count = ns.Learn.Plural(view.n, COUNT[view.kind][1], COUNT[view.kind][2])
	end
	if view.similar then
		count = count .. " of similar (level " .. view.similar[1] .. " to " .. view.similar[2] .. ")"
	end
	lines[1] = { left = TITLE[view.kind], right = count, lr = 1, lg = 0.82, lb = 0, rr = 0.6, rg = 0.6, rb = 0.6 }
	if view.n < 1 then
		return lines
	end
	for _, item in ipairs(Top(view)) do
		local text, quality = ItemText(item.id, view)
		local r, g, b = 1, 1, 1
		if quality then
			r, g, b = QualityColor(quality)
		end
		lines[#lines + 1] = { left = "  " .. text, right = Share(item.times, view.n), lr = r, lg = g, lb = b, rr = r, rg = g, rb = b }
	end
	return lines
end

local function AddLines(tooltip, lines)
	for _, line in ipairs(lines) do
		tooltip:AddDoubleLine(line.left, line.right, line.lr, line.lg, line.lb, line.rr, line.rg, line.rb)
	end
	added = added + 1
end

-- ---------------------------------------------------------------------------
-- Creatures
-- ---------------------------------------------------------------------------

-- The lines for a creature, by its GUID and (when the game has it) its unit
-- token: its kills (with "Show kills and drops"), then what it skins for (with
-- the gatherer lines); nil when there is nothing to say.
function Gatherer.ForUnit(guid, unit)
	local kind, id = ns.Learn.ParseGUID(guid)
	if (kind ~= "Creature" and kind ~= "Vehicle") or not id then
		return nil
	end
	local lines = {}
	local function Append(more)
		for _, line in ipairs(more) do
			lines[#lines + 1] = line
		end
	end
	local s = ns.settings
	if s.kills then
		local kills = ns.Learn.ForKills(id)
		if kills then
			Append(Gatherer.Lines(kills))
		end
	end
	local level, ctype
	if unit then
		level = ns.Plain(ns.Call(UnitLevel, unit))
		ctype = ns.Plain(select(2, ns.Call(UnitCreatureType, unit)))
		ns.Learn.NoteMob(id, level, ctype)
	end
	if s.gatherer then
		local view = ns.Learn.ForMob(id, level, ctype)
		if view then
			Append(Gatherer.Lines(view))
		elseif ctype == BEAST then
			Append(Gatherer.Lines(nil))
		end
	end
	return #lines > 0 and lines or nil
end

local function OnUnit(tooltip, data)
	if tooltip ~= GameTooltip or not ns.settings or not (ns.settings.gatherer or ns.settings.kills) then
		return
	end
	local unit = ns.Text(select(2, ns.Call(tooltip.GetUnit, tooltip)))
	local guid = type(data) == "table" and ns.Text(data.guid)
	if not guid and unit then
		guid = ns.Text(ns.Call(UnitGUID, unit))
	end
	if not guid then
		return -- (a player's GUID is no creature's: ForUnit says nothing)
	end
	local lines = Gatherer.ForUnit(guid, unit)
	if lines then
		AddLines(tooltip, lines)
	end
end

-- ---------------------------------------------------------------------------
-- World objects: pools, veins, herbs
-- ---------------------------------------------------------------------------

-- The object's name: its tooltip data's first line, or the tooltip's own.
local function ObjectName(tooltip, data)
	local lines = type(data) == "table" and data.lines
	local first = type(lines) == "table" and lines[1]
	local name = type(first) == "table" and ns.Text(first.leftText)
	if not name then
		local text = _G[(ns.Text(ns.Call(tooltip.GetName, tooltip)) or "GameTooltip") .. "TextLeft1"]
		name = text and ns.Text(ns.Call(text.GetText, text))
	end
	return name
end

function Gatherer.ForObject(name, entry)
	local view = ns.Learn.ForObject(name, entry)
	return view and Gatherer.Lines(view) or nil
end

local function OnObject(tooltip, data)
	if tooltip ~= GameTooltip then
		return
	end
	local name = ObjectName(tooltip, data)
	local guid = type(data) == "table" and ns.Text(data.guid)
	local kind, entry = ns.Learn.ParseGUID(guid)
	if kind ~= "GameObject" then
		entry = nil
	end
	lastObject = { name = name, entry = entry, guid = guid ~= nil }
	ns.Learn.NoteHover(name, entry)
	if not ns.settings or not ns.settings.gatherer or not name then
		return
	end
	local lines = Gatherer.ForObject(name, entry)
	if lines then
		AddLines(tooltip, lines)
	end
end

-- ---------------------------------------------------------------------------
-- Hooks
-- ---------------------------------------------------------------------------

local function Guarded(where, fn)
	return function(...)
		local ok, err = pcall(fn, ...)
		if not ok then
			ns.ReportOnce(where, err)
		end
	end
end

-- An older client without the tooltip data processor: after the game has put
-- something in the world in the tooltip, the lines are added and the tooltip
-- laid out again.
local function OnWorldCursor(tooltip)
	if not ns.Known(ns.Call(tooltip.IsShown, tooltip)) then
		return
	end
	local before = ns.Plain(ns.Call(tooltip.NumLines, tooltip)) or 0
	if ns.Text(select(2, ns.Call(tooltip.GetUnit, tooltip))) then
		OnUnit(tooltip, nil)
	else
		OnObject(tooltip, nil)
	end
	if (ns.Plain(ns.Call(tooltip.NumLines, tooltip)) or 0) > before then
		tooltip:Show()
	end
end

function Gatherer.Init()
	if hooked ~= "none" then
		return
	end
	local processor = TooltipDataProcessor
	local types = Enum and Enum.TooltipDataType
	if type(processor) == "table" and type(processor.AddTooltipPostCall) == "function" and type(types) == "table"
		and types.Unit and types.Object then
		processor.AddTooltipPostCall(types.Unit, Guarded("gatherer", OnUnit))
		processor.AddTooltipPostCall(types.Object, Guarded("gatherer", OnObject))
		hooked = "processor"
	elseif GameTooltip and type(GameTooltip.SetWorldCursor) == "function" then
		hooksecurefunc(GameTooltip, "SetWorldCursor", Guarded("gatherer", OnWorldCursor))
		hooked = "world cursor"
	end
end

function Gatherer.HookedBy()
	return hooked
end

function Gatherer.DebugLine()
	local o = lastObject
	return string.format("gatherer lines %s, kill lines %s, added to %d tooltips, hooked by %s. Last world object: %s.",
		ns.settings.gatherer and "on" or "off", ns.settings.kills and "on" or "off", added, hooked,
		o and string.format("\"%s\"%s%s", tostring(o.name), o.entry and (" #" .. o.entry) or "", o.guid and " (with GUID)" or " (no GUID)") or "none yet")
end
