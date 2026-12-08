-- SPDX-License-Identifier: MIT
-- TipTrail
-- Learning: notes what your skinning, fishing, mining and herb gathering give
-- you, so the gatherer lines can say what a creature skins for, or what a
-- fishing pool, vein or herb gives, and how often; and which creatures you
-- killed and what their corpses held, for the kill lines. The game tells addons
-- nothing about drop rates: every number here comes from your own loot.
--
-- How a loot window is told apart:
--   skinning, mining, herbs  you cast the gathering spell (UNIT_SPELLCAST_SENT
--                            names it, and the vein or herb you cast it on),
--                            then the loot opens. Skins are noted by the kind
--                            of creature (its ID, from the loot's source);
--                            veins and herbs by their name.
--   fishing                  the game says so (IsFishingLoot). A catch whose
--                            source is the fishing bobber is open water (noted
--                            by zone); from anything else, a fishing pool
--                            (noted by the pool's object ID). The pool's name
--                            is learned from what you point at while you fish
--                            it: names you pointed at that cast (from a little
--                            before it, not before the last catch) get a vote,
--                            and the one you pointed at last, just before the
--                            catch, is taken to be your bobber, not the pool.
--   pick pocket              left out (the creature is alive).
--   anything else            a corpse's loot: for each creature among the
--                            loot's sources, one corpse looted, with the items
--                            it held (coins aside). Each corpse counts once,
--                            however often it is opened.
--
-- How a kill is noticed (the combat log is closed to addons):
--   PARTY_KILL   you, your pet or your group killed something. The game hides
--                who died at times (a secret value); then this says nothing.
--   UNIT_LOOT    a corpse you may loot appeared. The game never hides this one,
--                so every kill that left you something is counted.
--   a loot window on a corpse not counted yet counts it too.
-- Each creature counts once (by its GUID; the last few hundred are kept).
-- A kill whose corpse held nothing for you and whose PARTY_KILL was hidden
-- goes uncounted: the drop chances are therefore out of the corpses you
-- looted, not out of the kills.
--
-- Where it is kept: twice. TipTrailDB.learned holds everything learned on all
-- your characters; TipTrailDB.characters["Name - Realm"].learned what this
-- character learned. Every loot goes into both; the setting "Numbers from"
-- (settings.lootFrom: "all" or "character") picks which one the tooltips and
-- the window show. Each has the same layout:
--   version  the layout of this table (Learn.VERSION). Each later version that
--            changes it brings older layouts up to date step by step (MIGRATIONS)
--            and never clears it. A layout newer than this version knows (after
--            going back to an older TipTrail) is left exactly as it is: read,
--            never written.
--   since    when learning started (or was last forgotten)
--   items    [item ID] = { name, quality, icon }: what an item was called when seen
--   mobs     [creature ID] = record: skins of that kind of creature; with its
--            name, level and creature type (for "similar creatures")
--   nodes    [vein or herb name] = record, with kind "mine" or "herb"
--   pools    [pool object ID] = record, with names = { [name] = votes }
--   water    [map ID] = record: open-water catches in that zone
--   bobber   [name] = votes: names that are your bobber, never a pool's
--   drops    [creature ID] = record of kills: k = times killed, n = corpses
--            looted (at most k), items and qty as below
-- A record is { n = times gathered, items = { [item ID] = times it was in the
-- loot }, qty = { [item ID] = how many in all } }.
--
-- Bad entries (a damaged file) are dropped one by one at login; the rest stays.
-- /trail reset leaves this alone; only Forget clears it.

local _, ns = ...

local Learn = {}
ns.Learn = Learn

Learn.VERSION = 1

-- Each layout change gets a step here: MIGRATIONS[n] turns layout n into n + 1.
local MIGRATIONS = {}

local LISTS = { "items", "mobs", "nodes", "pools", "water", "bobber", "drops" }

-- The gathering spells, every rank (WoW Forever's IDs; their names are looked
-- up too, in the game's language, in case a rank has another ID).
local SPELL_IDS = {
	skin = { 8613, 8617, 8618, 10768 }, -- Skinning
	mine = { 2575, 2576, 3564, 10248 }, -- Mining
	herb = { 2366, 2368, 3570, 11993 }, -- Herb Gathering
	fish = { 7620, 7731, 7732, 18248 }, -- Fishing
	pick = { 921 }, -- Pick Pocket (its loot is not a corpse's)
}
Learn.SPELL_IDS = SPELL_IDS
local KIND_ORDER = { "skin", "mine", "herb", "fish", "pick" }
local KIND_SPELL = { skin = "Skinning", mine = "Mining", herb = "Herb Gathering", fish = "Fishing", pick = "Pick Pocket" }

-- Seconds from casting to the loot opening that still count as that gathering
-- (fishing waits for the bite).
local WAIT = { skin = 15, mine = 15, herb = 15, fish = 45, pick = 15 }
local BOBBER = 35591 -- the fishing bobber's object ID
local BOBBER_GAP = 3 -- what you pointed at this many seconds before a catch is taken to be the bobber
local HOVER_BEFORE = 10 -- pointing this many seconds before casting still counts for the pool's name
local MAX_HOVERS = 12 -- world objects remembered (names and times)
local MAX_KINDS = 24 -- kinds of item kept per creature, pool, vein or herb (the rarest go first)
local SIMILAR_LEVELS = 2 -- "similar creatures": same creature type, this many levels either side
local MAX_CORPSES = 300 -- creatures remembered as killed or looted this session (so each counts once)

local account -- TipTrailDB.learned: all characters
local character -- TipTrailDB.characters["Name - Realm"].learned: this character (nil until its name is known)
local readOnly = {} -- [pool] = true for a newer TipTrail's layout
local corpses, corpseOrder = {}, {} -- [GUID] = { killed, looted }: creatures seen dying or looted this session
local kills = 0 -- kills noted this session
local killSources = { party = 0, loot = 0, window = 0, hidden = 0 } -- how they were noticed (for /trail debug)
local kindOfSpell, kindOfName, spellNames = {}, {}, {}
local pending -- { kind, target, at, cast }: the gathering spell cast last
local handled = false -- this loot window has been looked at
local hovers = {} -- { name, at, entry }: world objects pointed at lately
local last -- the last loot noted: { kind, where, at }
local lastCatch = -math.huge -- when the last fish was caught: what you pointed at before that counted for it
local counted = 0 -- loot windows noted this session
local stamp = 0 -- goes up each time something is learned (for caches)
local saidReadOnly = false

-- ---------------------------------------------------------------------------
-- Saved data: repaired entry by entry, never cleared
-- ---------------------------------------------------------------------------

local Finite = ns.Finite

-- A whole count of at least 1, or nil.
local function Count(value)
	if Finite(value) and value >= 1 then
		return math.floor(value)
	end
	return nil
end

local function ValidID(key)
	return type(key) == "number" and Finite(key) and key >= 0 and key == math.floor(key)
end

local function RepairVotes(votes)
	if type(votes) ~= "table" then
		return {}
	end
	for name, n in pairs(votes) do
		votes[name] = (type(name) == "string" and name ~= "") and Count(n) or nil
	end
	return votes
end

-- A record made sound, or nil when nothing in it is usable.
local function RepairRecord(rec)
	if type(rec) ~= "table" then
		return nil
	end
	local n = Count(rec.n)
	if not n then
		return nil
	end
	local items = type(rec.items) == "table" and rec.items or {}
	local qty = type(rec.qty) == "table" and rec.qty or {}
	local goodItems, goodQty = {}, {}
	for id, times in pairs(items) do
		local t = Count(times)
		if ValidID(id) and id > 0 and t then
			goodItems[id] = math.min(t, n) -- in at most every loot
			goodQty[id] = math.max(Count(qty[id]) or 0, goodItems[id])
		end
	end
	rec.n, rec.items, rec.qty = n, goodItems, goodQty
	if rec.name ~= nil and type(rec.name) ~= "string" then
		rec.name = nil
	end
	if rec.level ~= nil and not Count(rec.level) then
		rec.level = nil
	end
	if rec.ctype ~= nil and not Count(rec.ctype) then
		rec.ctype = nil
	end
	if rec.kind ~= nil and rec.kind ~= "mine" and rec.kind ~= "herb" then
		rec.kind = nil
	end
	if rec.names ~= nil then
		rec.names = RepairVotes(rec.names)
	end
	return rec
end

local function RepairRecords(list, keyIsName)
	for key, rec in pairs(list) do
		local goodKey = keyIsName and (type(key) == "string" and key ~= "") or (not keyIsName and ValidID(key))
		local good = goodKey and RepairRecord(rec)
		if not good then
			list[key] = nil
		end
	end
end

local function RepairItems(items)
	for id, info in pairs(items) do
		if not ValidID(id) or id == 0 or type(info) ~= "table" then
			items[id] = nil
		else
			if type(info.name) ~= "string" then
				info.name = nil
			end
			if not Finite(info.quality) then
				info.quality = nil
			end
			if not Finite(info.icon) and type(info.icon) ~= "string" then
				info.icon = nil
			end
		end
	end
end

-- The kills of one kind of creature: k = times killed, n = corpses looted (at
-- most k), with the items they held. nil when nothing in it is usable.
local function RepairDrop(rec)
	if type(rec) ~= "table" then
		return nil
	end
	local k = Count(rec.k)
	if not k then
		return nil
	end
	local n = Finite(rec.n) and rec.n >= 0 and math.min(math.floor(rec.n), k) or 0
	local items = type(rec.items) == "table" and rec.items or {}
	local qty = type(rec.qty) == "table" and rec.qty or {}
	local goodItems, goodQty = {}, {}
	for id, times in pairs(items) do
		local t = Count(times)
		if ValidID(id) and id > 0 and t and n > 0 then
			goodItems[id] = math.min(t, n) -- in at most every corpse
			goodQty[id] = math.max(Count(qty[id]) or 0, goodItems[id])
		end
	end
	rec.k, rec.n, rec.items, rec.qty = k, n, goodItems, goodQty
	if rec.name ~= nil and type(rec.name) ~= "string" then
		rec.name = nil
	end
	return rec
end

local function RepairDrops(list)
	for key, rec in pairs(list) do
		if not ValidID(key) or not RepairDrop(rec) then
			list[key] = nil
		end
	end
end

-- One place what was learned is kept (holder.learned: the account's, or a
-- character's), brought up to this version's layout, dropping only what is
-- broken. Returns it, and whether it is a newer TipTrail's (read, never written).
local function Prepare(holder)
	local l = holder.learned
	if type(l) ~= "table" then
		l = {}
		holder.learned = l
	end
	stamp = stamp + 1
	if Finite(l.version) and l.version > Learn.VERSION then
		readOnly[l] = true -- a newer TipTrail's layout: left exactly as it is
		return l
	end
	readOnly[l] = nil
	l.version = Count(l.version) or 1
	while l.version < Learn.VERSION do
		local step = MIGRATIONS[l.version]
		if step then
			step(l)
		end
		l.version = l.version + 1
	end
	for _, key in ipairs(LISTS) do
		if type(l[key]) ~= "table" then
			l[key] = {}
		end
	end
	if not Finite(l.since) then
		l.since = time()
	end
	RepairItems(l.items)
	RepairRecords(l.mobs, false)
	RepairRecords(l.nodes, true)
	RepairRecords(l.pools, false)
	RepairRecords(l.water, false)
	RepairVotes(l.bobber)
	RepairDrops(l.drops)
	return l
end

-- At start-up (Core's InitDB): what all characters learned.
function Learn.Init(db)
	account = Prepare(db)
	character = nil
end

-- This character's own (its entry in TipTrailDB.characters), once the game
-- has said who is playing.
function Learn.UseCharacter(entry)
	character = Prepare(entry)
	ns.Options.Refresh()
end

-- Where a loot is noted: every place kept, but not a newer TipTrail's.
local function Pools()
	local list = {}
	for _, pool in ipairs({ account, character }) do
		if pool and not readOnly[pool] then
			list[#list + 1] = pool
		end
	end
	return list
end

-- What the tooltips and the window show: this character's own, or all
-- characters' ("Numbers from").
local function Shown()
	if ns.settings and ns.settings.lootFrom == "character" then
		return character
	end
	return account
end

-- Whether what is shown is a newer TipTrail's.
function Learn.IsReadOnly()
	local pool = Shown()
	return pool ~= nil and readOnly[pool] == true
end

-- Whether this character's own numbers can be shown yet (its name known).
function Learn.HasCharacter()
	return character ~= nil
end

-- Says once, after login, when something learned is a newer TipTrail's.
function Learn.SayIfReadOnly()
	if not saidReadOnly and next(readOnly) ~= nil then
		saidReadOnly = true
		ns.Print("what was learned was saved by a newer TipTrail. This version shows it but adds nothing to it, so nothing is lost; update TipTrail to keep learning.")
	end
end

-- Clears one place what was learned is kept. Returns "cleared", or "newer"
-- for a newer TipTrail's (left alone).
local function Clear(pool)
	if readOnly[pool] then
		return "newer"
	end
	for _, key in ipairs(LISTS) do
		pool[key] = {}
	end
	pool.since = time()
	return "cleared"
end

-- Clears what is shown (the window's Forget button, /trail forget yes): with
-- "Numbers from" all characters, everything learned on every character; with
-- this character, only its own. Returns whether anything was cleared, and
-- whether something was left alone because a newer TipTrail saved it.
function Learn.Forget()
	local cleared, newer = false, false
	local list = {}
	if Shown() == account then
		list[1] = account
		for _, entry in pairs(type(ns.db.characters) == "table" and ns.db.characters or {}) do
			if type(entry) == "table" and type(entry.learned) == "table" then
				list[#list + 1] = entry.learned
			end
		end
	elseif character then
		list[1] = character
	end
	for _, pool in ipairs(list) do
		if Clear(pool) == "newer" then
			newer = true
		else
			cleared = true
		end
	end
	stamp = stamp + 1
	hovers = {}
	ns.Options.Refresh()
	return cleared, newer
end

-- ---------------------------------------------------------------------------
-- GUIDs
-- ---------------------------------------------------------------------------

-- "Creature-0-1-2-3-<ID>-<spawn>" and the like: its kind and the ID of what it
-- is (a creature's or an object's), or nil.
function Learn.ParseGUID(guid)
	guid = ns.Text(guid)
	if not guid then
		return nil
	end
	local kind, id = string.match(guid, "^(%a+)%-[^-]*%-[^-]*%-[^-]*%-[^-]*%-(%d+)%-")
	id = tonumber(id)
	if not kind or not id then
		return nil
	end
	return kind, id
end

-- ---------------------------------------------------------------------------
-- Noting loot
-- ---------------------------------------------------------------------------

local function Record(list, key)
	local rec = list[key]
	if type(rec) ~= "table" then
		rec = { n = 0, items = {}, qty = {} }
		list[key] = rec
	end
	return rec
end

-- One more loot into a record: items = { [item ID] = how many }.
local function Add(rec, items)
	rec.n = rec.n + 1
	for id, quantity in pairs(items) do
		rec.items[id] = (rec.items[id] or 0) + 1
		rec.qty[id] = (rec.qty[id] or 0) + quantity
	end
	-- Keep it small: past MAX_KINDS kinds of item, the rarest go.
	local kinds = {}
	for id in pairs(rec.items) do
		kinds[#kinds + 1] = id
	end
	if #kinds > MAX_KINDS then
		table.sort(kinds, function(a, b)
			if rec.items[a] ~= rec.items[b] then
				return rec.items[a] > rec.items[b]
			end
			return a < b
		end)
		for i = MAX_KINDS + 1, #kinds do
			rec.items[kinds[i]], rec.qty[kinds[i]] = nil, nil
		end
	end
end

local function NoteItem(id, name, quality, icon)
	for _, pool in ipairs(Pools()) do
		local info = pool.items[id]
		if type(info) ~= "table" then
			info = {}
			pool.items[id] = info
		end
		info.name = name or info.name
		info.quality = quality or info.quality
		info.icon = icon or info.icon
	end
end

-- The names pointed at from `since` on, newest first, each once; and the one
-- pointed at last if that was within BOBBER_GAP seconds of `now`.
local function HoveredSince(since, now)
	local names, seen, lastName = {}, {}, nil
	for i = #hovers, 1, -1 do
		local h = hovers[i]
		if h.at >= since then
			if i == #hovers and now - h.at <= BOBBER_GAP then
				lastName = h.name
			elseif not seen[h.name] then
				seen[h.name] = true
				names[#names + 1] = h.name
			end
		end
	end
	return names, lastName
end

local function Vote(votes, name, n)
	votes[name] = (votes[name] or 0) + (n or 1)
end

-- A name taken for your bobber rather than for a pool (it was voted the bobber
-- at least as often as it was voted this pool), in what a pool kept learned.
local function IsBobber(pool, name, poolVotes)
	local votes = pool and pool.bobber
	local b = type(votes) == "table" and votes[name]
	return Finite(b) and b >= (poolVotes or 0)
end

local function NoteFishing(source, items, now)
	local kind, entry = Learn.ParseGUID(source)
	local since = math.max((pending and pending.kind == "fish" and pending.at or now - 30) - HOVER_BEFORE, lastCatch)
	local names, bobberName = HoveredSince(since, now)
	lastCatch = now
	local map = ns.Plain(ns.Call(C_Map and C_Map.GetBestMapForUnit, "player")) or 0
	for _, pool in ipairs(Pools()) do
		if bobberName then
			Vote(pool.bobber, bobberName)
		end
		if kind == "GameObject" and entry and entry ~= BOBBER then
			local rec = Record(pool.pools, entry)
			Add(rec, items)
			rec.names = rec.names or {}
			for _, name in ipairs(names) do
				if name ~= bobberName then
					Vote(rec.names, name)
				end
			end
		else
			Add(Record(pool.water, map), items)
		end
	end
	if kind == "GameObject" and entry and entry ~= BOBBER then
		return "pool " .. entry
	end
	return "open water, map " .. map
end

-- ---------------------------------------------------------------------------
-- Kills
-- ---------------------------------------------------------------------------

-- What this session knows of a creature that died or was looted, by its GUID
-- (the oldest forgotten past MAX_CORPSES).
local function Corpse(guid)
	local c = corpses[guid]
	if not c then
		c = {}
		corpses[guid] = c
		corpseOrder[#corpseOrder + 1] = guid
		while #corpseOrder > MAX_CORPSES do
			corpses[table.remove(corpseOrder, 1)] = nil
		end
	end
	return c
end

local function Kills(pool, id)
	local rec = pool.drops[id]
	if type(rec) ~= "table" then
		rec = { k = 0, n = 0, items = {}, qty = {} }
		pool.drops[id] = rec
	end
	return rec
end

-- A creature killed (by you, your pet or your group): counted once, by its
-- GUID. how: "party", "loot" or "window" (for /trail debug). True when it
-- counted now.
local function NoteKill(guid, how)
	local what, id = Learn.ParseGUID(guid)
	if (what ~= "Creature" and what ~= "Vehicle") or not id then
		return false
	end
	local corpse = Corpse(guid)
	if corpse.killed then
		return false
	end
	corpse.killed = true
	for _, pool in ipairs(Pools()) do
		local rec = Kills(pool, id)
		rec.k = rec.k + 1
	end
	kills = kills + 1
	killSources[how] = killSources[how] + 1
	stamp = stamp + 1
	return true
end

-- A corpse looted: what it held, once per corpse.
local function NoteCorpse(source, items)
	local what, id = Learn.ParseGUID(source)
	if (what ~= "Creature" and what ~= "Vehicle") or not id then
		return nil
	end
	NoteKill(source, "window")
	local corpse = Corpse(source)
	if corpse.looted then
		return nil -- opened again: what is left was in the first count
	end
	corpse.looted = true
	for _, pool in ipairs(Pools()) do
		local rec = Kills(pool, id)
		Add(rec, items)
		rec.n = math.min(rec.n, rec.k)
	end
	return "corpse of creature " .. id
end

-- PARTY_KILL: you, your pet or someone in your group killed something. The
-- game hides who died at times; then this says nothing (UNIT_LOOT tells).
function Learn.OnPartyKill(_, targetGUID)
	if not ns.settings or not ns.settings.learn then
		return
	end
	local guid = ns.Text(targetGUID)
	if not guid then
		if ns.IsSecret(targetGUID) then
			killSources.hidden = killSources.hidden + 1
		end
		return
	end
	if NoteKill(guid, "party") then
		ns.Options.Refresh()
	end
end

-- UNIT_LOOT: a creature's corpse has loot for you (or no longer has). A
-- corpse with loot for you is a kill of yours or your group's.
function Learn.OnUnitLoot(guid, hasLoot)
	if not ns.settings or not ns.settings.learn or ns.Known(hasLoot) ~= true then
		return
	end
	guid = ns.Text(guid)
	if guid and NoteKill(guid, "loot") then
		ns.Options.Refresh()
	end
end

-- ---------------------------------------------------------------------------
-- Noting a loot window
-- ---------------------------------------------------------------------------

local function NoteLoot(kind, source, items, now)
	if kind == "fish" then
		return NoteFishing(source, items, now)
	elseif kind == "drop" then
		return NoteCorpse(source, items)
	elseif kind == "skin" then
		local what, id = Learn.ParseGUID(source)
		if (what ~= "Creature" and what ~= "Vehicle") or not id then
			return nil
		end
		for _, pool in ipairs(Pools()) do
			local rec = Record(pool.mobs, id)
			Add(rec, items)
			rec.name = (pending and pending.target) or rec.name
		end
		-- The corpse is usually your target while you skin it: its level and type.
		if ns.Text(ns.Call(UnitGUID, "target")) == source then
			Learn.NoteMob(id, ns.Plain(ns.Call(UnitLevel, "target")), ns.Plain(select(2, ns.Call(UnitCreatureType, "target"))))
		end
		return "creature " .. id
	end
	-- Mining and herbs: by the vein's or herb's name, as the cast named it.
	local name = pending and pending.target
	if not name then
		return nil
	end
	for _, pool in ipairs(Pools()) do
		local rec = Record(pool.nodes, name)
		rec.kind = kind
		Add(rec, items)
	end
	return (kind == "mine" and "vein " or "herb ") .. name
end

-- A loot window opened (LOOT_READY, then LOOT_OPENED: the first is used).
function Learn.OnLoot()
	if handled then
		return
	end
	handled = true
	if #Pools() == 0 or not ns.settings or not ns.settings.learn then
		pending = nil -- that cast's loot came and went: a later corpse is not its
		return
	end
	local now = GetTime()
	local kind
	if ns.Known(ns.Call(IsFishingLoot)) == true then
		kind = "fish"
	elseif pending and pending.kind ~= "fish" and now - pending.at <= WAIT[pending.kind] then
		kind = pending.kind
	else
		kind = "drop" -- a corpse (or a chest, a container: those are left out)
	end
	if kind == "pick" then
		pending = nil
		return -- a living creature's pockets
	end
	local slots = ns.Plain(ns.Call(GetNumLootItems)) or 0
	local bySource, order = {}, {}
	for slot = 1, slots do
		-- Every slot's source (coins too: a corpse with only coins was looted).
		local source = ns.Text((ns.Call(GetLootSourceInfo, slot))) or "?"
		if not bySource[source] then
			bySource[source] = {}
			order[#order + 1] = source
		end
		local link = ns.Text(ns.Call(GetLootSlotLink, slot))
		local id = link and tonumber(string.match(link, "item:(%d+)"))
		if id and id > 0 then
			local icon, name, quantity, _, quality = ns.Call(GetLootSlotInfo, slot)
			NoteItem(id, ns.Text(name), ns.Plain(quality), ns.Plain(icon) or ns.Text(icon))
			bySource[source][id] = (bySource[source][id] or 0) + math.max(1, math.floor(ns.Plain(quantity) or 1))
		end
	end
	local where
	for _, source in ipairs(order) do
		if kind == "drop" or next(bySource[source]) ~= nil then
			where = NoteLoot(kind, source, bySource[source], now) or where
		end
	end
	pending = nil
	if where then
		counted = counted + 1
		last = { kind = kind, where = where, at = now }
		stamp = stamp + 1
		ns.Options.Refresh()
	end
end

function Learn.OnLootClosed()
	handled = false
end

-- UNIT_SPELLCAST_SENT: the spell and what it was cast on (a vein's or herb's name).
function Learn.OnCastSent(unit, target, castGUID, spellID)
	if ns.Text(unit) ~= "player" then
		return
	end
	local id = ns.Plain(spellID)
	if not id then
		return
	end
	local kind = kindOfSpell[id]
	if not kind then
		local name = ns.Text(ns.Call(C_Spell and C_Spell.GetSpellName, id))
		kind = name and kindOfName[name]
	end
	if kind then
		local name = ns.Text(target)
		pending = { kind = kind, target = (name and name ~= "") and name or nil, at = GetTime(), cast = ns.Text(castGUID) }
	end
end

-- UNIT_SPELLCAST_FAILED / _INTERRUPTED: the gathering did not happen.
function Learn.OnCastFailed(unit, castGUID)
	if ns.Text(unit) ~= "player" or not pending or not pending.cast then
		return
	end
	if ns.Text(castGUID) == pending.cast then
		pending = nil
	end
end

-- A world object was pointed at (Gatherer.lua): its name, and its object ID
-- when the game said.
function Learn.NoteHover(name, entry)
	name = ns.Text(name)
	if not name or name == "" then
		return
	end
	hovers[#hovers + 1] = { name = name, at = GetTime(), entry = entry }
	while #hovers > MAX_HOVERS do
		table.remove(hovers, 1)
	end
	-- Pointing at a pool the game names by its object ID settles its name.
	if entry and ns.settings and ns.settings.learn then
		for _, pool in ipairs(Pools()) do
			local rec = pool.pools[entry]
			if type(rec) == "table" and not (rec.names and rec.names[name] and rec.names[name] >= 5) then
				rec.names = rec.names or {}
				Vote(rec.names, name, 5)
				stamp = stamp + 1
			end
		end
	end
end

-- A creature's level and type, seen while it was pointed at or targeted (for
-- "similar creatures"). Only for creatures already skinned.
function Learn.NoteMob(id, level, ctype)
	if not (ns.settings and ns.settings.learn) then
		return
	end
	level, ctype = Count(level), Count(ctype)
	for _, pool in ipairs(Pools()) do
		local rec = pool.mobs[id]
		if type(rec) == "table" and ((level and rec.level ~= level) or (ctype and rec.ctype ~= ctype)) then
			rec.level = level or rec.level
			rec.ctype = ctype or rec.ctype
			stamp = stamp + 1
		end
	end
end

-- ---------------------------------------------------------------------------
-- Reading what was learned (Gatherer.lua, the window, /trail learned)
-- ---------------------------------------------------------------------------

function Learn.Stamp()
	return stamp
end

-- Reading is careful: a newer TipTrail's data (read only) may be laid out
-- otherwise, so anything not as this version expects is passed over.
local EMPTY = {}
local function List(key)
	local pool = Shown()
	local list = pool and pool[key]
	return type(list) == "table" and list or EMPTY
end

local function Usable(rec)
	return type(rec) == "table" and Finite(rec.n) and rec.n > 0 and type(rec.items) == "table"
end

function Learn.Item(id)
	local info = List("items")[id]
	return type(info) == "table" and info or nil
end

-- A view: { kind, n, items = { [item ID] = times } } over one or more records.
local function View(kind, records, extra)
	local view = { kind = kind, n = 0, items = {} }
	for _, rec in ipairs(records) do
		if Usable(rec) then
			view.n = view.n + rec.n
			for id, times in pairs(rec.items) do
				if Finite(times) then
					view.items[id] = (view.items[id] or 0) + times
				end
			end
		end
	end
	for k, v in pairs(extra or {}) do
		view[k] = v
	end
	return view.n > 0 and view or nil
end

-- The pool's name: the one voted most, leaving out names that are your bobber.
local function PoolName(rec)
	local best, votes = nil, 0
	local names = type(rec) == "table" and type(rec.names) == "table" and rec.names or EMPTY
	for name, n in pairs(names) do
		if type(name) == "string" and Finite(n) and not IsBobber(Shown(), name, n) and (n > votes or (n == votes and best and name < best)) then
			best, votes = name, n
		end
	end
	return best
end
Learn.PoolName = PoolName

-- What a creature skins for: { kind = "skin", n, items } when it was skinned;
-- else, with similar creatures (same type, a level or two either side),
-- { ..., similar = { low, high } }; else nil.
function Learn.ForMob(id, level, ctype)
	local rec = List("mobs")[id]
	if Usable(rec) then
		return View("skin", { rec })
	end
	level, ctype = Count(level), Count(ctype)
	if not level or not ctype then
		return nil
	end
	local found = {}
	for _, other in pairs(List("mobs")) do
		if Usable(other) and other.ctype == ctype and Finite(other.level) and math.abs(other.level - level) <= SIMILAR_LEVELS then
			found[#found + 1] = other
		end
	end
	return View("skin", found, { similar = { math.max(1, level - SIMILAR_LEVELS), level + SIMILAR_LEVELS } })
end

-- What a world object gives: a vein or herb by its name, a fishing pool by its
-- object ID (when the game says it) or by its learned name. Every pool with
-- that name counts together (the same kind of pool can have several IDs).
function Learn.ForObject(name, entry)
	name = ns.Text(name)
	if name then
		local node = List("nodes")[name]
		if Usable(node) then
			return View(node.kind == "herb" and "herb" or "mine", { node })
		end
	end
	local records = {}
	local byEntry = entry and List("pools")[entry]
	local poolName = (type(byEntry) == "table" and PoolName(byEntry)) or name
	for poolEntry, rec in pairs(List("pools")) do
		if poolEntry == entry or (poolName and PoolName(rec) == poolName) then
			records[#records + 1] = rec
		end
	end
	return View("fish", records)
end

-- The kills of a kind of creature: { kind = "drop", k = times killed, n =
-- corpses looted, items = { [item ID] = corpses it was on } }, or nil when it
-- was never killed.
function Learn.ForKills(id)
	local rec = List("drops")[id]
	if type(rec) ~= "table" or not Finite(rec.k) or rec.k < 1 then
		return nil
	end
	local view = { kind = "drop", k = rec.k, n = Finite(rec.n) and rec.n or 0, items = {} }
	for itemID, times in pairs(type(rec.items) == "table" and rec.items or EMPTY) do
		if Finite(times) then
			view.items[itemID] = times
		end
	end
	return view
end

local function Plural(n, one, many)
	return n .. " " .. (n == 1 and one or many)
end
Learn.Plural = Plural

-- Totals: { mobs, skins, pools, catches, nodes, gathered, zones, water,
-- killed (kinds of creature), kills, looted }.
function Learn.Totals()
	local t = { mobs = 0, skins = 0, pools = 0, catches = 0, nodes = 0, gathered = 0, zones = 0, water = 0, killed = 0, kills = 0, looted = 0 }
	for _, pair in ipairs({ { "mobs", "mobs", "skins" }, { "pools", "pools", "catches" }, { "nodes", "nodes", "gathered" }, { "water", "zones", "water" } }) do
		for _, rec in pairs(List(pair[1])) do
			if Usable(rec) then
				t[pair[2]], t[pair[3]] = t[pair[2]] + 1, t[pair[3]] + rec.n
			end
		end
	end
	for id in pairs(List("drops")) do
		local view = Learn.ForKills(id)
		if view then
			t.killed, t.kills, t.looted = t.killed + 1, t.kills + view.k, t.looted + view.n
		end
	end
	return t
end

-- Whose numbers are shown, for chat and the window: "all characters" or "this character".
function Learn.ShownWhose()
	return (ns.settings and ns.settings.lootFrom == "character") and "this character" or "all characters"
end

function Learn.Summary()
	local t = Learn.Totals()
	local whose = " (" .. Learn.ShownWhose() .. ")"
	if ns.settings and ns.settings.lootFrom == "character" and not character then
		return "Nothing to show yet for this character: the game has not said who is playing."
	end
	if t.skins + t.catches + t.gathered + t.water + t.kills == 0 then
		return "Nothing learned yet" .. whose .. ": kill, skin, fish, mine or pick herbs, and what you get is noted."
	end
	local parts = {}
	if t.kills > 0 then
		parts[#parts + 1] = Plural(t.killed, "kind of creature", "kinds of creature") .. " killed (" .. Plural(t.kills, "kill", "kills")
			.. ", " .. t.looted .. " looted)"
	end
	if t.skins > 0 then
		parts[#parts + 1] = Plural(t.mobs, "kind of creature", "kinds of creature") .. " (" .. Plural(t.skins, "skin", "skins") .. ")"
	end
	if t.catches > 0 then
		parts[#parts + 1] = Plural(t.pools, "fishing pool", "fishing pools") .. " (" .. Plural(t.catches, "catch", "catches") .. ")"
	end
	if t.gathered > 0 then
		parts[#parts + 1] = Plural(t.nodes, "kind of vein or herb", "kinds of vein or herb") .. " (" .. Plural(t.gathered, "gathered", "gathered") .. ")"
	end
	if t.water > 0 then
		parts[#parts + 1] = "open water in " .. Plural(t.zones, "zone", "zones") .. " (" .. Plural(t.water, "catch", "catches") .. ")"
	end
	return "Learned" .. whose .. ": " .. table.concat(parts, ", ") .. "."
end

-- ---------------------------------------------------------------------------
-- Start-up and diagnosis
-- ---------------------------------------------------------------------------

function Learn.Start()
	for kind, ids in pairs(SPELL_IDS) do
		for _, id in ipairs(ids) do
			kindOfSpell[id] = kind
			local name = ns.Text(ns.Call(C_Spell and C_Spell.GetSpellName, id))
			if name then
				kindOfName[name] = kind
				spellNames[kind] = spellNames[kind] or name
			end
		end
	end
	ns.On("UNIT_SPELLCAST_SENT", Learn.OnCastSent)
	ns.On("UNIT_SPELLCAST_FAILED", Learn.OnCastFailed)
	ns.On("UNIT_SPELLCAST_INTERRUPTED", Learn.OnCastFailed)
	ns.On("LOOT_READY", Learn.OnLoot)
	ns.On("LOOT_OPENED", Learn.OnLoot)
	ns.On("LOOT_CLOSED", Learn.OnLootClosed)
	ns.On("PARTY_KILL", Learn.OnPartyKill)
	ns.On("UNIT_LOOT", Learn.OnUnitLoot)
end

function Learn.DebugLines()
	local lines = {}
	local s = ns.settings
	local function Layout(pool)
		if not pool then
			return "not known yet"
		end
		return "v" .. tostring(pool.version) .. (readOnly[pool] and " (a newer TipTrail's: read only)" or "")
	end
	lines[#lines + 1] = string.format("Learning %s; all characters' layout %s, this character's %s; numbers from %s; %d loots noted this session.",
		s.learn and "on" or "off", Layout(account), Layout(character), Learn.ShownWhose(), counted)
	lines[#lines + 1] = string.format("Kills this session: %d (noticed by PARTY_KILL %d, UNIT_LOOT %d, a loot window %d; PARTY_KILL hidden %d).",
		kills, killSources.party, killSources.loot, killSources.window, killSources.hidden)
	local spells = {}
	for _, kind in ipairs(KIND_ORDER) do
		spells[#spells + 1] = KIND_SPELL[kind] .. " " .. (spellNames[kind] and ("\"" .. spellNames[kind] .. "\"") or "NOT FOUND")
	end
	lines[#lines + 1] = "Spells: " .. table.concat(spells, ", ") .. "."
	local now = GetTime()
	lines[#lines + 1] = "Waiting for loot: " .. (pending and string.format("%s on %s, cast %.1f s ago", pending.kind,
		pending.target or "(nothing named)", now - pending.at) or "nothing") .. "."
	lines[#lines + 1] = "Last noted: " .. (last and string.format("%s, %s, %.0f s ago", last.kind, last.where, now - last.at) or "nothing this session") .. "."
	local names = {}
	for i = #hovers, math.max(1, #hovers - 3), -1 do
		names[#names + 1] = hovers[i].name .. (hovers[i].entry and (" #" .. hovers[i].entry) or "")
	end
	lines[#lines + 1] = "Pointed at lately: " .. (#names > 0 and table.concat(names, ", ") or "nothing") .. "."
	lines[#lines + 1] = Learn.Summary()
	return lines
end
