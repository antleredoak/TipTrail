# SPDX-License-Identifier: MIT
"""Mutation check for TipTrail: break one line at a time and see that the suite notices.

Usage:  python3 mutate.py --addon <TipTrail folder> --ui <wow-ui-source>/Interface/AddOns [--soak 600] [--jobs N]

Not listed, as equivalent in the stand-in (or in the game):
  - the anchor-type test in OnWorldCursor (IsInCorner already refuses those);
  - the look's checks for an embedded tooltip (none of the tooltips it colors is one;
    kept in case the game ever makes one so);
  - the slider's "refreshing" guard (a refresh sets the value the setting has, so the
    setter is never called with a new one);
  - dropping the state when the first placement fails (the next frame drops it);
  - Learn.OnCastFailed's own check of the unit (the stand-in only sends the player's);
  - the "names" table made in NoteFishing (Record makes records without it, and a
    pool is always given names by then);
  - the minimap button's FitIcon guard for a missing size (the stand-in always has one).
"""
import argparse, concurrent.futures, os, pathlib, shutil, subprocess, sys, tempfile

_p = argparse.ArgumentParser()
_p.add_argument("--addon", required=True)
_p.add_argument("--ui", required=True)
_p.add_argument("--soak", type=int, default=600)
_p.add_argument("--jobs", type=int, default=os.cpu_count() or 2)
_a = _p.parse_args()
SRC = pathlib.Path(_a.addon).resolve()
HERE = pathlib.Path(__file__).resolve().parent
NAME = next(SRC.glob("*.toc")).stem

M = [
    # Kills and drops; settings for all characters, or this character only
    ("Learn.lua", "\tif corpse.killed then\n\t\treturn false", "\tif false then\n\t\treturn false"),
    ("Learn.lua", "\tif (what ~= \"Creature\" and what ~= \"Vehicle\") or not id then\n\t\treturn false", "\tif not id then\n\t\treturn false"),
    ("Learn.lua", "\tif corpse.looted then\n\t\treturn nil", "\tif false then\n\t\treturn nil"),
    ("Learn.lua", "\tNoteKill(source, \"window\")\n", "\n"),
    ("Learn.lua", "\t\t\tkillSources.hidden = killSources.hidden + 1\n", "\n"),
    ("Learn.lua", "or ns.Known(hasLoot) ~= true then", "or not hasLoot then"),
    ("Learn.lua", "\tif kind == \"pick\" then\n\t\tpending = nil\n\t\treturn", "\tif false then\n\t\tpending = nil\n\t\treturn"),
    ("Learn.lua", "\t\tpending = nil -- that cast's loot came and went", "\t\t-- that cast's loot came and went"),
    ("Learn.lua", "\t\tif kind == \"drop\" or next(bySource[source]) ~= nil then", "\t\tif next(bySource[source]) ~= nil then"),
    ("Learn.lua", "and math.min(math.floor(rec.n), k) or 0", "and math.floor(rec.n) or 0"),
    ("Learn.lua", "\t\t\tgoodItems[id] = math.min(t, n) -- in at most every corpse", "\t\t\tgoodItems[id] = t -- in at most every corpse"),
    ("Learn.lua", "if ValidID(id) and id > 0 and t and n > 0 then", "if ValidID(id) and id > 0 and t then"),
    ("Learn.lua", "\t\tif not ValidID(key) or not RepairDrop(rec) then", "\t\tif not RepairDrop(rec) then"),
    ("Learn.lua", "\tRepairDrops(l.drops)\n", "\n"),
    ("Learn.lua", "\tif ns.settings and ns.settings.lootFrom == \"character\" then\n\t\treturn character", "\tif false then\n\t\treturn character"),
    ("Learn.lua", "\tfor _, pool in ipairs({ account, character }) do", "\tfor _, pool in ipairs({ account }) do"),
    ("Learn.lua", "\t\t\t\tlist[#list + 1] = entry.learned\n", "\n"),
    ("Learn.lua", "t.kills + view.k, t.looted + view.n", "t.kills + view.k, t.looted"),
    ("Learn.lua", "\tns.On(\"UNIT_LOOT\", Learn.OnUnitLoot)\n", "\n"),
    ("Learn.lua", "\tns.On(\"PARTY_KILL\", Learn.OnPartyKill)\n", "\n"),
    ("Gatherer.lua", "lr = r, lg = g, lb = b, rr = r, rg = g, rb = b", "lr = r, lg = g, lb = b, rr = 1, rg = 1, rb = 1"),
    ("Gatherer.lua", "(view.n > 0 and (view.n .. \" looted\") or \"none looted\")", "(view.n .. \" looted\")"),
    ("Gatherer.lua", "\tif s.gatherer then\n\t\tlocal view = ns.Learn.ForMob(id, level, ctype)", "\tif true then\n\t\tlocal view = ns.Learn.ForMob(id, level, ctype)"),
    ("Options.lua", "\tlearnedRows.drops.value:SetText(t.kills > 0", "\tlearnedRows.drops.value:SetText(false"),
    ("Core.lua", "if type(name) ~= \"string\" or name == \"\" or type(entry) ~= \"table\" then", "if type(entry) ~= \"table\" then"),
    ("Core.lua", "\t\t\tentry.own = entry.own == true or nil", "\t\t\tentry.own = entry.own or nil"),
    ("Core.lua", "\t\t\t\tif type(entry.settings) ~= \"table\" then\n\t\t\t\t\tCopyProfile(db, entry)", "\t\t\t\tif false then\n\t\t\t\t\tCopyProfile(db, entry)"),
    ("Core.lua", "\t\t\tif next(entry) == nil then\n\t\t\t\tcharacters[name] = nil", "\t\t\tif false then\n\t\t\t\tcharacters[name] = nil"),
    ("Core.lua", "\tif ns.character and not known then", "\tif false then"),
    ("Core.lua", "\tif entry and entry.own and type(entry.settings) == \"table\" then\n\t\tns.profile = entry", "\tif entry and type(entry.settings) == \"table\" then\n\t\tns.profile = entry"),
    ("Core.lua", "\t\tbutton.settings = ns.profile.minimap\n", "\n"),
    ("Core.lua", "\t\tto[key] = Copy(from[key])", "\t\tto[key] = from[key]"),
    ("Core.lua", "\t\tout[k] = Copy(v)", "\t\tout[k] = v"),
    ("Core.lua", "\t\tif type(entry.settings) ~= \"table\" then\n\t\t\tCopyProfile(ns.db, entry)", "\t\tif true then\n\t\t\tCopyProfile(ns.db, entry)"),
    ("Core.lua", "\telse\n\t\tentry.own = nil\n\tend", "\tend"),
    ("Core.lua", "if not name or name == \"\" or not realm", "if not name or not realm"),
    ("Core.lua", "or not realm or realm == \"\" then", "or not realm then"),
    ("Core.lua", "\t\t\telseif tries < 30 then", "\t\t\telseif false then"),
    ("Core.lua", "\telseif not ns.character then\n\t\tns.UseProfile()", "\telseif false then\n\t\tns.UseProfile()"),
    ("Core.lua", "WHOSE_WORDS[string.lower(string.gsub(text or \"\", \"[%s%-_]\", \"\"))]", "WHOSE_WORDS[string.lower(text or \"\")]"),
    ("Core.lua", "and key ~= \"scope\" and key ~= \"lootFrom\" then", "and key ~= \"scope\" then"),
    ("Core.lua", "\tRepairCharacters(db)\n", "\n"),
    ("Options.lua", "\t\t\t\t\treturn ProfileWord() == value", "\t\t\t\t\treturn value == \"all\""),
    ("Options.lua", "ProfileWord() == \"all\" and \"character\" or \"all\"", "\"character\""),
    # Following (from Tag Along's list)
    ("Follow.lua", "if settings.mode == \"stay\" then\n\t\tcursorX, cursorY = state.fixedX", "if settings.mode == \"stick\" then\n\t\tcursorX, cursorY = state.fixedX"),
    ("Follow.lua", "local x, y = cursorX / scale, cursorY / scale", "local x, y = cursorX, cursorY"),
    ("Follow.lua", "if h > 0 and x + distance + width > screenWidth and x - distance - width >= 0 then", "if h > 0 and x + distance + width > screenWidth then"),
    ("Follow.lua", "elseif h < 0 and x - distance - width < 0 and x + distance + width <= screenWidth then", "elseif false then"),
    ("Follow.lua", "if v < 0 and y - distance - height < 0 and y + distance + height <= screenHeight then", "if v < 0 and y - height < 0 and y + distance + height <= screenHeight then"),
    ("Follow.lua", "elseif v > 0 and y + distance + height > screenHeight and y - distance - height >= 0 then", "elseif v > 0 and y + distance + height > screenHeight + 50 and y - distance - height >= 0 then"),
    ("Follow.lua", "screenWidth = screenWidth * uiScale / scale", "screenWidth = screenWidth"),
    ("Follow.lua", "local targetX, targetY = x + h * distance, y + v * distance", "local targetX, targetY = x + h * distance, y - v * distance"),
    ("Follow.lua", "if settings.mode == \"glide\" and state.point == point and state.x then", "if settings.mode == \"glide\" and state.x then"),
    ("Follow.lua", "local step = 1 - math.exp(-GLIDE_RATE * (elapsed or 0))", "local step = 0.5"),
    ("Follow.lua", "if force or point ~= state.point or newX ~= state.x or newY ~= state.y then", "if point ~= state.point or newX ~= state.x or newY ~= state.y then"),
    ("Follow.lua", "if not settings.inCombat and InCombatLockdown() then", "if settings.inCombat and InCombatLockdown() then"),
    ("Follow.lua", "if editMode and editMode.IsEditModeActive and editMode:IsEditModeActive() then", "if false then"),
    ("Follow.lua", "\tif Forbidden(tooltip) then\n\t\treturn false\n\tend\n\treturn type", "\tif false then\n\t\treturn false\n\tend\n\treturn type"),
    ("Follow.lua", "\treturn ns.IsSecret(answer) or answer == true\nend\nFollow.Forbidden", "\treturn answer == true\nend\nFollow.Forbidden"),
    ("Follow.lua", "\treturn ns.IsSecret(answer) or answer == true\nend\nFollow.Forbidden", "\treturn answer ~= false\nend\nFollow.Forbidden"),
    ("Follow.lua", "if tooltip:GetAnchorType() ~= \"ANCHOR_NONE\" then\n\t\treturn false\n\tend\n\tlocal corner", "if false then\n\t\treturn false\n\tend\n\tlocal corner"),
    ("Follow.lua", "if tooltip:GetOwner() ~= state.owner or tooltip:GetAnchorType() ~= \"ANCHOR_NONE\" then", "if tooltip:GetAnchorType() ~= \"ANCHOR_NONE\" then"),
    ("Follow.lua", "if Forbidden(tooltip) or Known(tooltip:IsShown()) ~= true then", "if Forbidden(tooltip) then"),
    ("Follow.lua", "if Forbidden(tooltip) or Known(tooltip:IsShown()) ~= true then", "if Forbidden(tooltip) or not tooltip:IsShown() then"),
    ("Follow.lua", "\treturn ns.IsSecret(answer) or answer == true\nend\n\nlocal states", "\treturn answer == true\nend\n\nlocal states"),
    ("Follow.lua", "\tif tooltip:GetNumPoints() ~= 1 then\n\t\treturn false\n\tend\n\tlocal point, relativeTo", "\tif false then\n\t\treturn false\n\tend\n\tlocal point, relativeTo"),
    ("Follow.lua", "and x ~= nil and y ~= nil and math.abs(x - state.x) <= DRIFT and math.abs(y - state.y) <= DRIFT", "and x ~= nil and y ~= nil"),
    ("Follow.lua", "if previous and previous.owner == owner and owner ~= UIParent then", "if previous and previous.owner == owner then"),
    ("Follow.lua", "if previous and ns.settings.mode == \"glide\" then", "if false then"),
    ("Follow.lua", "\tif next(states) == nil then\n\t\tdriver:SetScript(\"OnUpdate\", nil)", "\tif false then\n\t\tdriver:SetScript(\"OnUpdate\", nil)"),
    ("Follow.lua", "\tif settings.scope == \"all\" then\n\t\tBegin(tooltip, parent, false)", "\tif settings.scope ~= \"nothing\" then\n\t\tBegin(tooltip, parent, false)"),
    ("Follow.lua", "if ns.settings.scope == \"world\" and not state.world then", "if false then"),
    ("Follow.lua", "\t\t\tstate.fixedX, state.fixedY = cursorX, cursorY\n", "\n"),
    # Core: helpers, saved data, setters, words
    ("Core.lua", "\tif reported[message] then\n\t\treturn\n\tend", "\tif false then\n\t\treturn\n\tend"),
    ("Core.lua", "\tif type(value) ~= \"number\" or IsSecret(value) or value ~= value then", "\tif type(value) ~= \"number\" or value ~= value then"),
    ("Core.lua", "\tif type(value) ~= \"string\" or IsSecret(value) then", "\tif type(value) ~= \"string\" then"),
    ("Core.lua", "\tif not saidError then\n\t\tsaidError = true", "\tif not saidError then\n\t\tsaidError = false"),
    ("Core.lua", "return (string.gsub(tostring(text), \"|\", \"||\"))", "return tostring(text)"),
    ("Core.lua", "\ts.distance = math.max(limit[1], math.min(limit[2], math.floor(s.distance + 0.5)))", "\ts.distance = math.floor(s.distance)"),
    ("Core.lua", "\t\tif not ns.IsChoice(key, s[key]) then", "\t\tif false then"),
    ("Core.lua", "\t\t\ts[key] = CleanColor(s[key]) or CopyColor(default)", "\t\t\ts[key] = s[key] or CopyColor(default)"),
    ("Core.lua", "\t\tout[i] = math.max(0, math.min(1, c))", "\t\tout[i] = c"),
    ("Core.lua", "\t\tif not Finite(c) then\n\t\t\treturn nil", "\t\tif type(c) ~= \"number\" then\n\t\t\treturn nil"),
    ("Core.lua", "\t\tif ns.DEFAULTS[key] == nil then\n\t\t\ts[key] = nil", "\t\tif false then\n\t\t\ts[key] = nil"),
    ("Core.lua", "\ts.preset = ns.Look.MatchPreset(s)\nend", "end"),
    ("Core.lua", "\t\tns.db.leatrixWarned = nil -- so", "\t\t-- so"),
    ("Core.lua", "return type(anchor) == \"number\" and anchor ~= 1", "return type(anchor) == \"number\""),
    ("Core.lua", "\tns.profile.minimap.angle = DEFAULT_ANGLE\n\tif ns.button then", "\tif ns.button then"),
    ("Core.lua", "\t\tbutton.icon:SetDesaturated(not on)", "\t\tbutton.icon:SetDesaturated(false)"),
    ("Core.lua", "\t\tbutton.icon:SetAlpha(on and 1 or 0.45)", "\t\tbutton.icon:SetAlpha(1)"),
    ("Core.lua", "\t\tbutton.border:SetDesaturated(not on)", "\t\tbutton.border:SetDesaturated(false)"),
    ("Core.lua", "\tif what ~= \"look\" and what ~= \"learn\" then\n\t\tns.Follow.Refresh()", "\tif true then\n\t\tns.Follow.Refresh()"),
    ("Core.lua", "\tns.settings.preset = ns.Look.MatchPreset(ns.settings)\n\tChanged(\"look\")", "\tChanged(\"look\")"),
    ("Core.lua", "local FLAGS = { enabled = \"follow\", flip = \"follow\", inCombat = \"follow\", styled = \"look\", gatherer = \"look\", kills = \"learn\", learn = \"learn\" }",
     "local FLAGS = { enabled = \"follow\", flip = \"follow\", inCombat = \"follow\", styled = \"follow\", gatherer = \"look\", kills = \"learn\", learn = \"learn\" }"),
    ("Core.lua", "\tcolor[1], color[2], color[3] = math.max(0, math.min(1, r)), math.max(0, math.min(1, g)), math.max(0, math.min(1, b))", "\tcolor[1], color[2], color[3] = r, g, b"),
    ("Core.lua", "\tcolor[4] = math.max(0, math.min(1, value))", "\tcolor[4] = value"),
    ("Core.lua", "\t\tns.settings[key] = COLOR_KEYS[key] and CopyColor(default) or default", "\t\tns.settings[key] = default"),
    ("Core.lua", "local side = SIDE_WORDS[string.lower(string.gsub(rest, \"[%s%-_,]\", \"\"))]", "local side = SIDE_WORDS[string.lower(rest)]"),
    ("Core.lua", "\t\tif not value or value < limit[1] or value > limit[2] then", "\t\tif not value then"),
    ("Core.lua", "\t\tif string.lower(rest) ~= \"yes\" then", "\t\tif false then"),
    ("Core.lua", "\t\tif not n or n < 0 or n > 100 then", "\t\tif not n then"),
    ("Core.lua", "\t\tns.SetOpacity(which, n / 100)", "\t\tns.SetOpacity(which, n)"),
    ("Core.lua", "\telseif command == \"debug\" then\n\t\tPrintDebug()", "\telseif command == \"debug\" then\n\t\tPrintStatus()"),
    ("Core.lua", "\t\tns.Safe(\"learned\", ns.Learn.SayIfReadOnly)", "\t\t-- (not said)"),
    # The look
    ("Look.lua", "\tif ns.settings and ns.settings.styled and style == nil and not embedded and not tooltip.IsEmbedded then", "\tif ns.settings and ns.settings.styled and not embedded and not tooltip.IsEmbedded then"),
    ("Look.lua", "\tif not Ours(tooltip) or Forbidden(tooltip) then\n\t\treturn", "\tif Forbidden(tooltip) then\n\t\treturn"),
    ("Look.lua", "\tif not Ours(tooltip) or Forbidden(tooltip) then\n\t\treturn", "\tif not Ours(tooltip) then\n\t\treturn"),
    ("Look.lua", "\tspecial[tooltip] = style ~= nil or nil", "\tspecial[tooltip] = nil"),
    ("Look.lua", "\t\tif slice and not tooltip.IsEmbedded and not special[tooltip] then", "\t\tif slice and not tooltip.IsEmbedded then"),
    ("Look.lua", "\t\t\telseif painted[tooltip] then\n\t\t\t\tUnpaint(tooltip, slice)", "\t\t\telseif false then\n\t\t\t\tUnpaint(tooltip, slice)"),
    ("Look.lua", "\t\t\t\tif not painted[tooltip] then\n\t\t\t\t\tRemember(tooltip, slice)", "\t\t\t\tif true then\n\t\t\t\t\tRemember(tooltip, slice)"),
    ("Look.lua", "\tslice:SetBorderColor(border[1], border[2], border[3], border[4])", "\tslice:SetBorderColor(border[1], border[2], border[3], 1)"),
    ("Look.lua", "\tslice:SetCenterColor(bg[1], bg[2], bg[3], bg[4])", "\tslice:SetCenterColor(bg[1], bg[2], bg[3], 1)"),
    ("Look.lua", "local TOOLTIPS = { \"GameTooltip\", \"ShoppingTooltip1\", \"ShoppingTooltip2\", \"ItemRefTooltip\" }", "local TOOLTIPS = { \"GameTooltip\", \"ShoppingTooltip1\", \"ItemRefTooltip\" }"),
    ("Look.lua", "\t\t\tand (not preset.styled or (SameColor(s.background, preset.background) and SameColor(s.border, preset.border))) then", "\t\t\tand (not preset.styled or SameColor(s.background, preset.background)) then"),
    ("Look.lua", "\t\tif math.abs(a[i] - b[i]) > 0.5 / 255 then", "\t\tif math.abs(a[i] - b[i]) > 0.5 then"),
    ("Look.lua", "\tif preset.background then\n\t\ts.background = ns.CopyColor(preset.background)", "\tif false then\n\t\ts.background = ns.CopyColor(preset.background)"),
    ("Look.lua", "gatherer = { styled = true, gatherer = true,", "gatherer = { styled = true, gatherer = false,"),
    # Learning
    ("Learn.lua", "\tif Finite(l.version) and l.version > Learn.VERSION then\n\t\treadOnly[l] = true", "\tif false then\n\t\treadOnly[l] = true"),
    ("Learn.lua", "\t\t\tgoodItems[id] = math.min(t, n) -- in at most every loot", "\t\t\tgoodItems[id] = t -- in at most every loot"),
    ("Learn.lua", "goodItems[id] = math.min(t, n) -- in at most every loot\n\t\t\tgoodQty[id] = math.max(Count(qty[id]) or 0, goodItems[id])", "goodItems[id] = math.min(t, n) -- in at most every loot\n\t\t\tgoodQty[id] = Count(qty[id]) or 0"),
    ("Learn.lua", "\t\tif ValidID(id) and id > 0 and t then", "\t\tif t then"),
    ("Learn.lua", "\t\tlocal good = goodKey and RepairRecord(rec)\n\t\tif not good then\n\t\t\tlist[key] = nil", "\t\tlocal good = goodKey and RepairRecord(rec)\n\t\tif false then\n\t\t\tlist[key] = nil"),
    ("Learn.lua", "\tRepairRecords(l.mobs, false)\n", "\n"),
    ("Learn.lua", "\tRepairVotes(l.bobber)\n", "\n"),
    ("Learn.lua", "\t\tvotes[name] = (type(name) == \"string\" and name ~= \"\") and Count(n) or nil", "\t\tvotes[name] = (type(name) == \"string\") and Count(n) or nil"),
    ("Learn.lua", "\tif readOnly[pool] then\n\t\treturn \"newer\"", "\tif false then\n\t\treturn \"newer\""),
    ("Learn.lua", "\t\tif pool and not readOnly[pool] then", "\t\tif pool then"),
    ("Learn.lua", "\tif #Pools() == 0 or not ns.settings or not ns.settings.learn then", "\tif #Pools() == 0 or not ns.settings then"),
    ("Learn.lua", "\tif handled then\n\t\treturn\n\tend\n\thandled = true", "\tif false then\n\t\treturn\n\tend\n\thandled = true"),
    ("Learn.lua", "function Learn.OnLootClosed()\n\thandled = false", "function Learn.OnLootClosed()\n\thandled = true"),
    ("Learn.lua", "\telseif pending and pending.kind ~= \"fish\" and now - pending.at <= WAIT[pending.kind] then", "\telseif pending and pending.kind ~= \"fish\" then"),
    ("Learn.lua", "\tif ns.Known(ns.Call(IsFishingLoot)) == true then\n\t\tkind = \"fish\"", "\tif pending and pending.kind == \"fish\" then\n\t\tkind = \"fish\""),
    ("Learn.lua", "\tif ns.Text(castGUID) == pending.cast then\n\t\tpending = nil", "\tif false then\n\t\tpending = nil"),
    ("Learn.lua", "\t\tkind = name and kindOfName[name]", "\t\tkind = nil"),
    ("Learn.lua", "\trec.n = rec.n + 1\n", "\trec.n = rec.n + 0\n"),
    ("Learn.lua", "\t\trec.items[id] = (rec.items[id] or 0) + 1", "\t\trec.items[id] = (rec.items[id] or 0) + quantity"),
    ("Learn.lua", "\tif #kinds > MAX_KINDS then", "\tif false then"),
    ("Learn.lua", "\t\tif (what ~= \"Creature\" and what ~= \"Vehicle\") or not id then", "\t\tif not id then"),
    ("Learn.lua", "\t\tif kind == \"GameObject\" and entry and entry ~= BOBBER then\n\t\t\tlocal rec = Record(pool.pools, entry)", "\t\tif kind == \"GameObject\" and entry then\n\t\t\tlocal rec = Record(pool.pools, entry)"),
    ("Learn.lua", "\t\t\t\tif name ~= bobberName then\n\t\t\t\t\tVote(rec.names, name)", "\t\t\t\tif true then\n\t\t\t\t\tVote(rec.names, name)"),
    ("Learn.lua", "\t\tif bobberName then\n\t\t\tVote(pool.bobber, bobberName)", "\t\tif false then\n\t\t\tVote(pool.bobber, bobberName)"),
    ("Learn.lua", "\t\t\tif i == #hovers and now - h.at <= BOBBER_GAP then", "\t\t\tif false then"),
    ("Learn.lua", "\tlastCatch = now\n", "\n"),
    ("Learn.lua", "\tif not name then\n\t\treturn nil\n\tend\n\tfor _, pool in ipairs(Pools()) do\n\t\tlocal rec = Record(pool.nodes, name)", "\tfor _, pool in ipairs(Pools()) do\n\t\tlocal rec = Record(pool.nodes, name or \"?\")"),
    ("Learn.lua", "\t\tif ns.Text(ns.Call(UnitGUID, \"target\")) == source then", "\t\tif false then"),
    ("Learn.lua", "\t\tif type(rec) == \"table\" and not (rec.names and rec.names[name] and rec.names[name] >= 5) then", "\t\tif type(rec) == \"table\" then"),
    ("Learn.lua", "\treturn Finite(b) and b >= (poolVotes or 0)", "\treturn false"),
    ("Learn.lua", "\t\tif Usable(other) and other.ctype == ctype and Finite(other.level) and math.abs(other.level - level) <= SIMILAR_LEVELS then",
     "\t\tif Usable(other) and Finite(other.level) and math.abs(other.level - level) <= SIMILAR_LEVELS then"),
    ("Learn.lua", "\t\tif poolEntry == entry or (poolName and PoolName(rec) == poolName) then", "\t\tif poolEntry == entry then"),
    ("Learn.lua", "\tpool.since = time()\n\treturn \"cleared\"", "\treturn \"cleared\""),
    ("Learn.lua", "\t\tpool[key] = {}\n", "\n"),
    # The gatherer lines
    ("Gatherer.lua", "local TOP = 3 -- items shown", "local TOP = 4 -- items shown"),
    ("Gatherer.lua", "\tif p > 0 and p < 1 then\n\t\treturn \"<1%\"", "\tif false then\n\t\treturn \"<1%\""),
    ("Gatherer.lua", "\t\tif a.times ~= b.times then\n\t\t\treturn a.times > b.times", "\t\tif a.times ~= b.times then\n\t\t\treturn a.times < b.times"),
    ("Gatherer.lua", "\t\treturn a.id < b.id", "\t\treturn a.id > b.id"),
    ("Gatherer.lua", "\tif s.kills then\n\t\tlocal kills = ns.Learn.ForKills(id)", "\tif true then\n\t\tlocal kills = ns.Learn.ForKills(id)"),
    ("Gatherer.lua", "\t\telseif ctype == BEAST then\n\t\t\tAppend(Gatherer.Lines(nil))", "\t\telseif ctype then\n\t\t\tAppend(Gatherer.Lines(nil))"),
    ("Gatherer.lua", "\tif not ns.settings or not ns.settings.gatherer or not name then\n\t\treturn", "\tif not ns.settings or not name then\n\t\treturn"),
    ("Gatherer.lua", "\tns.Learn.NoteHover(name, entry)\n", "\n"),
    ("Gatherer.lua", "\tif kind ~= \"GameObject\" then\n\t\tentry = nil", "\tif false then\n\t\tentry = nil"),
    ("Gatherer.lua", "\tif (ns.Plain(ns.Call(tooltip.NumLines, tooltip)) or 0) > before then\n\t\ttooltip:Show()", "\tif false then\n\t\ttooltip:Show()"),
    ("Gatherer.lua", "\t\tcount = count .. \" of similar (level \" .. view.similar[1] .. \" to \" .. view.similar[2] .. \")\"", "\t\tcount = count"),
    ("Gatherer.lua", "\t\tif quality then\n\t\t\tr, g, b = QualityColor(quality)", "\t\tif false then\n\t\t\tr, g, b = QualityColor(quality)"),
    # The window
    ("Options.lua", "\t\tns.Safe(\"options\", set, not get())", "\t\tns.Safe(\"options\", set, true)"),
    ("Options.lua", "\t\tcheck.mark:SetShown(value == true)", "\t\tcheck.mark:SetShown(true)"),
    ("Options.lua", "\t\tif forgetArmedUntil and now <= forgetArmedUntil then", "\t\tif true then"),
    ("Options.lua", "\t\tColor(row.text, row.dimWhen() and GREY or GOLD)", "\t\tColor(row.text, GOLD)"),
    ("Options.lua", "\ttexts.leatrix:SetShown(ns.LeatrixMovesTooltips())", "\ttexts.leatrix:SetShown(false)"),
    ("Options.lua", "\tif ns.settings.gatherer then\n\t\tfor _, line in ipairs(ns.Gatherer.Lines(Options.SAMPLE)) do", "\tif false then\n\t\tfor _, line in ipairs(ns.Gatherer.Lines(Options.SAMPLE)) do"),
    ("Options.lua", "\tif ns.settings.enabled and ns.settings.scope == \"world\" then\n\t\tGameTooltip:AddLine(\"This box", "\tif false then\n\t\tGameTooltip:AddLine(\"This box"),
    ("Options.lua", "\t\t\t\tns.SetColor(which, previous.r, previous.g, previous.b)", "\t\t\t\t-- (kept)"),
]

def Try(item):
    i, (fname, old, new) = item
    tmp = pathlib.Path(tempfile.mkdtemp()) / NAME
    try:
        shutil.copytree(SRC, tmp, ignore=shutil.ignore_patterns("tests"))
        text = (tmp / fname).read_text()
        if text.count(old) != 1:
            return i, f"pattern found {text.count(old)} times in {fname}: {old[:60]!r}"
        (tmp / fname).write_text(text.replace(old, new))
        r = subprocess.run([sys.executable, str(HERE / "run.py"), "--addon", str(tmp), "--ui", _a.ui, "--soak", str(_a.soak)],
                           capture_output=True, text=True)
        return i, None if r.returncode != 0 else f"NOT caught: {fname}: {old[:80]!r}"
    finally:
        shutil.rmtree(tmp.parent, ignore_errors=True)


# The suite must pass unbroken at this soak length first, or every mutation would
# look caught (a soak coverage floor not met at 600 steps once did just that).
_base = subprocess.run([sys.executable, str(HERE / "run.py"), "--addon", str(SRC), "--ui", _a.ui, "--soak", str(_a.soak)],
                       capture_output=True, text=True)
if _base.returncode != 0:
    print(_base.stdout[-2000:])
    sys.exit(f"the unbroken suite fails at --soak {_a.soak}: fix that first")

with concurrent.futures.ThreadPoolExecutor(max_workers=_a.jobs) as pool:
    results = sorted(pool.map(Try, enumerate(M, 1)))
missed = [(i, why) for i, why in results if why]
for i, why in missed:
    print(f"{i}: {why}")
print(f"{len(M) - len(missed)} of {len(M)} caught")
sys.exit(1 if missed else 0)
