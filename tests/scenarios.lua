-- SPDX-License-Identifier: MIT
-- Scenarios for TipTrail. Each runs in a fresh client (see run.py, mock_base.lua, world.lua).

SCENARIOS, SCENARIO_NAMES = {}, {}
local count, failures, allowErrors

local function Scenario(name, fn)
	SCENARIOS[name] = fn
	SCENARIO_NAMES[#SCENARIO_NAMES + 1] = name
end

local function fail(msg)
	failures[#failures + 1] = msg
end
local function ok(cond, msg)
	count = count + 1
	if not cond then fail(msg or "check failed") end
end
local function eq(actual, expected, msg)
	count = count + 1
	if actual ~= expected then
		fail((msg or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
	end
end
local function near(actual, expected, eps, msg)
	count = count + 1
	if type(actual) ~= "number" or math.abs(actual - expected) > (eps or 1e-6) then
		fail((msg or "value") .. ": expected about " .. tostring(expected) .. ", got " .. tostring(actual))
	end
end

function RunScenario(name)
	count, failures, allowErrors = 0, {}, false
	local fine, err = xpcall(SCENARIOS[name], debug.traceback)
	if not fine then fail("error: " .. tostring(err)) end
	if not allowErrors and #M.errors > 0 then
		fail("errors reached the error handler: " .. table.concat(M.errors, " | "))
	end
	if not allowErrors and type(TipTrailDB) == "table" and type(TipTrailDB.errors) == "table" and #TipTrailDB.errors > 0 then
		fail("errors logged in TipTrailDB.errors: " .. tostring(TipTrailDB.errors[1].message))
	end
	return #failures == 0, count, failures
end

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- The game's own functions before any addon hooked them, and where the
-- running addon's frames start (for a reload).
local pristine
local addonFrames

-- A reload (/reload, or the next login) within a scenario: as in the game, the
-- last addon instance is gone: its frames forget their events and scripts, its
-- hooks are taken off, its timers dropped. The saved data is what is passed in.
local function Retire()
	if not addonFrames then return end
	for i = addonFrames, #M.frames do
		local f = M.frames[i]
		f.events = {}
		if f.scripts then f.scripts.OnUpdate, f.scripts.OnEvent = nil, nil end
	end
	GameTooltip_SetDefaultAnchor = pristine.anchor
	rawset(GameTooltip, "SetWorldCursor", pristine.world)
	SharedTooltip_SetBackdropStyle = pristine.style
	if TooltipDataProcessor then TooltipDataProcessor.post = {} end
	M.timers = {}
	M.hooks = 0
end

-- opts.db: saved data; opts.leatrix: Leatrix Plus's saved data; opts.before:
-- runs before the addon loads; opts.quick: no settling.
local function Boot(opts)
	opts = opts or {}
	pristine = pristine or { anchor = GameTooltip_SetDefaultAnchor, world = rawget(GameTooltip, "SetWorldCursor"), style = SharedTooltip_SetBackdropStyle }
	Retire()
	TipTrailDB = opts.db
	LeaPlusDB = opts.leatrix
	if opts.before then opts.before() end
	addonFrames = #M.frames + 1
	local ns = M.LoadAddon(ADDON_NAME, ADDON_FILES)
	M.Start(ADDON_NAME)
	if not opts.quick then
		M.Run(7, 0.5)
	end
	return ns
end

local function Slash(text)
	SlashCmdList.TIPTRAIL(text)
end

local function ChatCount(text)
	local n = 0
	for _, line in ipairs(M.chat) do
		if string.find(line, text, 1, true) then n = n + 1 end
	end
	return n
end
local function LastChat()
	return M.chat[#M.chat] or ""
end

local function At(tip)
	return (tip or GameTooltip):GetPoint(1)
end

local function InCorner(tip)
	local _, relativeTo = At(tip)
	return relativeTo == GameTooltipDefaultContainer
end

-- A frame of the game's UI whose tooltip goes in the corner (a unit frame, say).
local function UIFrame(name)
	local f = CreateFrame("Button", name, UIParent)
	f:SetSize(100, 40)
	return f
end

local function DriverIdle()
	for _, frame in ipairs(M.frames) do
		if frame.scripts and frame.scripts.OnUpdate and frame ~= Minimap then
			return false
		end
	end
	return true
end

-- Where the tooltip should be, worked out from the screen and the settings.
local DIR = {
	TOPLEFT = { -1, 1 }, TOP = { 0, 1 }, TOPRIGHT = { 1, 1 }, LEFT = { -1, 0 }, RIGHT = { 1, 0 },
	BOTTOMLEFT = { -1, -1 }, BOTTOM = { 0, -1 }, BOTTOMRIGHT = { 1, -1 },
}
local FACING = {
	["1,1"] = "BOTTOMLEFT", ["0,1"] = "BOTTOM", ["-1,1"] = "BOTTOMRIGHT", ["1,0"] = "LEFT", ["-1,0"] = "RIGHT",
	["1,-1"] = "TOPLEFT", ["0,-1"] = "TOP", ["-1,-1"] = "TOPRIGHT",
}
local function Expected(s, cx, cy, tip)
	tip = tip or GameTooltip
	local scale = tip:GetEffectiveScale()
	local x, y = cx / scale, cy / scale
	local d = s.distance
	local h, v = DIR[s.side][1], DIR[s.side][2]
	if s.flip and not M.secretSize then
		local W, H = M.screenW / scale, M.screenH / scale
		local w, ht = M.tipW, M.tipH
		if h == 1 and x + d + w > W and x - d - w >= 0 then h = -1
		elseif h == -1 and x - d - w < 0 and x + d + w <= W then h = 1 end
		if v == -1 and y - d - ht < 0 and y + d + ht <= H then v = 1
		elseif v == 1 and y + d + ht > H and y - d - ht >= 0 then v = -1 end
	end
	return FACING[h .. "," .. v], x + h * d, y + v * d
end

local function CheckAt(point, x, y, msg, tip)
	local p, rel, rp, px, py = At(tip)
	eq(p, point, (msg or "") .. " point")
	ok(rel == UIParent, (msg or "") .. " anchored to UIParent")
	eq(rp, "BOTTOMLEFT", (msg or "") .. " relative point")
	near(px, x, 1e-6, (msg or "") .. " x")
	near(py, y, 1e-6, (msg or "") .. " y")
end

-- ---------------------------------------------------------------------------
-- Loading
-- ---------------------------------------------------------------------------

Scenario("loads cleanly, with defaults and both hooks", function()
	local ns = Boot()
	ok(ns.Follow and ns.Options and ns.MinimapButton, "modules present")
	eq(SLASH_TIPTRAIL1, "/trail", "slash 1")
	eq(SLASH_TIPTRAIL2, "/tiptrail", "slash 2")
	ok(type(SlashCmdList.TIPTRAIL) == "function", "slash handler")
	local s = TipTrailDB.settings
	eq(s.enabled, true, "enabled")
	eq(s.mode, "stick", "mode")
	eq(s.side, "BOTTOMRIGHT", "side")
	eq(s.flip, true, "flip")
	eq(s.distance, 24, "distance")
	eq(s.scope, "all", "scope")
	eq(s.inCombat, true, "inCombat")
	eq(TipTrailDB.minimap.angle, 145, "minimap angle")
	eq(TipTrailDB.minimap.hide, false, "minimap shown")
	eq(M.hooks, 3, "three hooks: SetDefaultAnchor and SetWorldCursor (following), SharedTooltip_SetBackdropStyle (the look)")
	eq(ns.Follow.HasWorldHook(), true, "world hook")
	eq(ns.version, TOC_VERSION, "version from the toc")
	eq(ChatCount("tooltips now follow your cursor"), 1, "welcome line")
	eq(TipTrailDB.welcomed, true, "welcomed saved")
	ok(DriverIdle(), "nothing runs every frame while no tooltip follows")
end)

Scenario("welcome line only once", function()
	Boot({ db = { welcomed = true } })
	eq(ChatCount("tooltips now follow your cursor"), 0, "no welcome line the second time")
end)

Scenario("saved data with broken values is repaired", function()
	Boot({ db = { settings = { mode = "fly", side = "NORTH", distance = 500, scope = 3, flip = "yes", inCombat = 1, enabled = "no" }, minimap = { angle = "x", hide = "maybe" }, errors = "none" } })
	local s = TipTrailDB.settings
	eq(s.mode, "stick", "mode")
	eq(s.side, "BOTTOMRIGHT", "side")
	eq(s.distance, 80, "distance clamped")
	eq(s.scope, "all", "scope")
	eq(s.flip, true, "flip")
	eq(s.inCombat, true, "inCombat")
	eq(s.enabled, true, "enabled")
	eq(TipTrailDB.minimap.angle, 145, "angle")
	eq(TipTrailDB.minimap.hide, false, "hide")
	ok(type(TipTrailDB.errors) == "table", "errors table")
	TipTrailDB.settings.distance = -3
	-- a second login with a negative distance
end)

Scenario("negative and fractional distances are clamped and rounded", function()
	Boot({ db = { settings = { distance = -3 } } })
	eq(TipTrailDB.settings.distance, 0, "clamped to 0")
end)

Scenario("fractional distance rounds", function()
	Boot({ db = { settings = { distance = 12.6 } } })
	eq(TipTrailDB.settings.distance, 13, "rounded")
end)

-- ---------------------------------------------------------------------------
-- Following
-- ---------------------------------------------------------------------------

Scenario("a corner tooltip sticks to the cursor", function()
	local ns = Boot()
	local frame = UIFrame("PlayerFrameStandIn")
	M.MoveCursor(960, 540)
	M.HoverUI(frame)
	CheckAt("TOPLEFT", 984, 516, "at once")
	eq(GameTooltip:GetNumPoints(), 1, "one anchor")
	eq(GameTooltip:GetOwner(), frame, "owner untouched")
	eq(GameTooltip:GetAnchorType(), "ANCHOR_NONE", "anchor type untouched")
	ok(GameTooltip:IsShown(), "shown")
	ok(ns.Follow.IsFollowing(GameTooltip), "following")
	M.MoveCursor(500, 300)
	M.Frame()
	CheckAt("TOPLEFT", 524, 276, "after a move")
	M.MoveCursor(501, 299)
	M.Frame()
	CheckAt("TOPLEFT", 525, 275, "after a small move")
	eq(GameTooltip.setOwnerCount, 1, "the addon never sets the owner")
	ok(not DriverIdle(), "running while it follows")
end)

Scenario("an unchanged cursor sets no new anchor", function()
	Boot()
	M.HoverUI(UIFrame())
	M.Frame()
	local before = GameTooltip.setPointCount
	M.Frame()
	M.Frame()
	eq(GameTooltip.setPointCount, before, "no SetPoint when nothing moved")
end)

Scenario("every side puts the facing corner by the cursor", function()
	local ns = Boot()
	local frame = UIFrame()
	local want = {
		TOPLEFT = { "BOTTOMRIGHT", 936, 564 }, TOP = { "BOTTOM", 960, 564 }, TOPRIGHT = { "BOTTOMLEFT", 984, 564 },
		LEFT = { "RIGHT", 936, 540 }, RIGHT = { "LEFT", 984, 540 },
		BOTTOMLEFT = { "TOPRIGHT", 936, 516 }, BOTTOM = { "TOP", 960, 516 }, BOTTOMRIGHT = { "TOPLEFT", 984, 516 },
	}
	local last
	for _, side in ipairs(ns.CHOICES.side.words) do
		local w = want[side]
		last = side
		ns.SetChoice("side", side)
		GameTooltip:Hide()
		M.Frame()
		M.HoverUI(frame)
		CheckAt(w[1], w[2], w[3], side)
		M.Frame()
		CheckAt(w[1], w[2], w[3], side .. " next frame")
	end
	eq(ns.SetChoice("side", "MIDDLE"), false, "unknown side refused")
	eq(TipTrailDB.settings.side, last, "last good side kept")
end)

Scenario("distance", function()
	local ns = Boot()
	ns.SetNumber("distance", 0)
	M.HoverUI(UIFrame())
	CheckAt("TOPLEFT", 960, 540, "distance 0")
	ns.SetNumber("distance", 80)
	M.Frame()
	CheckAt("TOPLEFT", 1040, 460, "distance 80")
	ns.SetNumber("distance", 200)
	eq(TipTrailDB.settings.distance, 80, "clamped high")
	ns.SetNumber("distance", -5)
	eq(TipTrailDB.settings.distance, 0, "clamped low")
	eq(ns.SetNumber("distance", "far"), false, "not a number refused")
	eq(ns.SetNumber("distance", 0 / 0), false, "NaN refused")
	eq(TipTrailDB.settings.distance, 0, "kept")
end)

Scenario("glide trails behind, then catches up", function()
	local ns = Boot()
	ns.SetChoice("mode", "glide")
	M.MoveCursor(960, 540)
	M.HoverUI(UIFrame())
	CheckAt("TOPLEFT", 984, 516, "starts at the cursor")
	M.MoveCursor(1160, 540)
	M.Frame(0.016)
	local _, _, _, x, y = At()
	local expect = 984 + 200 * (1 - math.exp(-14 * 0.016))
	near(x, expect, 1e-6, "one frame later, part of the way")
	ok(x > 984 and x < 1184, "between")
	near(y, 516, 1e-6, "y unchanged")
	M.Run(1, 0.016)
	CheckAt("TOPLEFT", 1184, 516, "caught up and snapped")
	local before = GameTooltip.setPointCount
	M.Frame(0.016)
	eq(GameTooltip.setPointCount, before, "still once there")
end)

Scenario("glide carries on from one thing to the next", function()
	local ns = Boot()
	ns.SetChoice("mode", "glide")
	M.MoveCursor(960, 540)
	M.HoverWorld("Wolf")
	CheckAt("TOPLEFT", 984, 516, "first")
	M.MoveCursor(1300, 540)
	M.HoverWorld("Bear")
	CheckAt("TOPLEFT", 984, 516, "the next one starts where the last one was")
	M.Frame(0.016)
	local _, _, _, x = At()
	ok(x > 984 and x < 1324, "gliding toward the new spot")
	M.Run(1, 0.016)
	CheckAt("TOPLEFT", 1324, 516, "arrives")
end)

Scenario("glide snaps when it flips", function()
	local ns = Boot()
	ns.SetChoice("mode", "glide")
	M.MoveCursor(1500, 540)
	M.HoverUI(UIFrame())
	CheckAt("TOPLEFT", 1524, 516, "right side")
	M.MoveCursor(1800, 540)
	M.Frame(0.016)
	CheckAt("TOPRIGHT", 1776, 516, "flipped: put straight on its new side")
end)

Scenario("stay holds still where it opened", function()
	local ns = Boot()
	ns.SetChoice("mode", "stay")
	M.MoveCursor(960, 540)
	M.HoverUI(UIFrame())
	CheckAt("TOPLEFT", 984, 516, "opens by the cursor")
	M.MoveCursor(200, 900)
	M.Run(0.5, 0.016)
	CheckAt("TOPLEFT", 984, 516, "has not moved")
	ok(ns.Follow.IsFollowing(GameTooltip), "still looked after")
end)

Scenario("stay: a refresh by the same frame keeps the spot, a new thing takes a new one", function()
	local ns = Boot()
	ns.SetChoice("mode", "stay")
	local unitFrame = UIFrame("TargetFrameStandIn")
	M.MoveCursor(960, 540)
	M.HoverUI(unitFrame)
	M.MoveCursor(1000, 600)
	M.Frame()
	-- The frame refreshes its tooltip the way UpdateTooltip does: into the corner again.
	GameTooltip_SetDefaultAnchor(GameTooltip, unitFrame)
	GameTooltip:SetText("refreshed")
	CheckAt("TOPLEFT", 984, 516, "same spot after the refresh")
	M.Frame()
	CheckAt("TOPLEFT", 984, 516, "and the frame after")
	M.HoverWorld("Kobold")
	CheckAt("TOPLEFT", 1024, 576, "something in the world: where the cursor is now")
	M.MoveCursor(1100, 700)
	M.HoverWorld("Another kobold")
	CheckAt("TOPLEFT", 1124, 676, "the next thing in the world: a new spot")
end)

Scenario("stick: a refresh by the same frame follows on", function()
	local ns = Boot()
	local unitFrame = UIFrame()
	M.HoverUI(unitFrame)
	M.MoveCursor(700, 700)
	GameTooltip_SetDefaultAnchor(GameTooltip, unitFrame)
	CheckAt("TOPLEFT", 724, 676, "refreshed at the cursor")
	ok(not InCorner(), "never left in the corner")
end)

-- ---------------------------------------------------------------------------
-- Edges and scale
-- ---------------------------------------------------------------------------

Scenario("flips near the right and bottom edges", function()
	local ns = Boot()
	local frame = UIFrame()
	M.MoveCursor(1800, 540)
	M.HoverUI(frame)
	M.Frame()
	CheckAt("TOPRIGHT", 1776, 516, "right edge: to the left")
	M.MoveCursor(960, 50)
	M.Frame()
	CheckAt("BOTTOMLEFT", 984, 74, "bottom edge: above")
	M.MoveCursor(1800, 50)
	M.Frame()
	CheckAt("BOTTOMRIGHT", 1776, 74, "corner: both")
	M.MoveCursor(1696, 540) -- 1696 + 24 + 200 = 1920: still fits
	M.Frame()
	CheckAt("TOPLEFT", 1720, 516, "exactly fits: no flip")
	M.MoveCursor(1697, 540)
	M.Frame()
	CheckAt("TOPRIGHT", 1673, 516, "one more: flips")
end)

Scenario("flip boundaries at the bottom edge", function()
	local ns = Boot()
	M.MoveCursor(960, 104) -- 104 - 24 - 80 = 0: still fits below
	M.HoverUI(UIFrame())
	M.Frame()
	CheckAt("TOPLEFT", 984, 80, "exactly fits below")
	M.MoveCursor(960, 103)
	M.Frame()
	CheckAt("BOTTOMLEFT", 984, 127, "one less: above")
	M.MoveCursor(960, 90) -- would not fit within the distance band either
	M.Frame()
	CheckAt("BOTTOMLEFT", 984, 114, "above")
end)

Scenario("flip boundaries at the top edge", function()
	local ns = Boot()
	ns.SetChoice("side", "TOP")
	M.MoveCursor(960, 976) -- 976 + 24 + 80 = 1080: fits above
	M.HoverUI(UIFrame())
	M.Frame()
	CheckAt("BOTTOM", 960, 1000, "exactly fits above")
	M.MoveCursor(960, 977)
	M.Frame()
	CheckAt("TOP", 960, 953, "one more: below")
end)

Scenario("a scaled tooltip flips at the screen's edge in its own units", function()
	local ns = Boot()
	GameTooltip:SetScale(1.25) -- the screen is 1536 x 864 of its units
	M.MoveCursor(1600, 540) -- 1280 units: 1280 + 24 + 200 = 1504, fits in 1536
	M.HoverUI(UIFrame())
	M.Frame()
	CheckAt("TOPLEFT", 1304, 408, "fits on the right in its own units")
	M.MoveCursor(1650, 540) -- 1320 units: 1320 + 24 + 200 = 1544 > 1536
	M.Frame()
	CheckAt("TOPRIGHT", 1296, 408, "flipped at its own edge")
	M.MoveCursor(1650, 100) -- 80 units: 80 - 24 - 80 < 0
	M.Frame()
	CheckAt("BOTTOMRIGHT", 1296, 104, "and at the bottom")
end)

Scenario("flips back at the left and top edges for the other sides", function()
	local ns = Boot()
	ns.SetChoice("side", "TOPLEFT")
	M.MoveCursor(100, 1050)
	M.HoverUI(UIFrame())
	M.Frame()
	CheckAt("TOPLEFT", 124, 1026, "top left corner of the screen: below right")
	ns.SetChoice("side", "LEFT")
	M.Frame()
	CheckAt("LEFT", 124, 1050, "left side near the left edge: right")
	ns.SetChoice("side", "TOP")
	M.Frame()
	CheckAt("TOP", 100, 1026, "above near the top: below")
end)

Scenario("no flip when the other side does not fit either, or when flipping is off", function()
	local ns = Boot()
	M.tipW = 1900
	M.MoveCursor(1800, 540)
	M.HoverUI(UIFrame())
	M.Frame()
	CheckAt("TOPLEFT", 1824, 516, "too wide for either side: stays, the game's clamping handles it")
	M.tipW = 200
	ns.SetFlag("flip", false)
	M.Frame()
	CheckAt("TOPLEFT", 1824, 516, "flipping off")
end)

Scenario("a secret tooltip size: no flip and no error", function()
	local ns = Boot()
	M.secretSize = true
	M.MoveCursor(1800, 50)
	M.HoverUI(UIFrame())
	M.Frame()
	CheckAt("TOPLEFT", 1824, 26, "stays on its side")
	ok(ns.Follow.IsFollowing(GameTooltip), "still following")
	M.MoveCursor(1700, 60)
	M.Frame()
	CheckAt("TOPLEFT", 1724, 36, "and moves")
end)

Scenario("UI scale", function()
	local ns = Boot()
	M.uiScale = 0.8
	M.MoveCursor(960, 540) -- pixels
	M.HoverUI(UIFrame())
	CheckAt("TOPLEFT", 1224, 651, "in the tooltip's units")
	M.MoveCursor(1800, 540) -- 2250 units: 2250 + 24 + 200 > 2400
	M.Frame()
	CheckAt("TOPRIGHT", 2226, 651, "flips at the scaled edge")
end)

Scenario("a tooltip with its own scale", function()
	Boot()
	GameTooltip:SetScale(1.25)
	M.MoveCursor(1000, 500)
	M.HoverUI(UIFrame())
	CheckAt("TOPLEFT", 824, 376, "in its own units")
end)

-- ---------------------------------------------------------------------------
-- Leaving tooltips alone
-- ---------------------------------------------------------------------------

Scenario("another owner takes the tooltip: left alone", function()
	local ns = Boot()
	M.HoverUI(UIFrame())
	local button = UIFrame("ActionButtonStandIn")
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	GameTooltip:SetText("Fireball")
	GameTooltip:Show()
	local before = GameTooltip.setPointCount
	M.MoveCursor(100, 100)
	M.Run(0.2, 0.016)
	eq(GameTooltip.setPointCount, before, "not moved")
	eq(GameTooltip:GetAnchorType(), "ANCHOR_RIGHT", "anchor kept")
	ok(not ns.Follow.IsFollowing(GameTooltip), "no longer following")
	ok(DriverIdle(), "idle again")
end)

Scenario("another addon places it for the same owner: left alone", function()
	local ns = Boot()
	local frame = UIFrame()
	M.HoverUI(frame)
	GameTooltip:SetOwner(frame, "ANCHOR_NONE")
	GameTooltip:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 0, -4)
	M.MoveCursor(100, 100)
	M.Frame()
	local p, rel, rp, x, y = At()
	eq(p, "TOPLEFT", "their point")
	ok(rel == frame, "their frame")
	eq(y, -4, "their offset")
	ok(not ns.Follow.IsFollowing(GameTooltip), "stopped")
end)

Scenario("another addon moves it a little: left alone", function()
	local ns = Boot()
	M.HoverUI(UIFrame())
	GameTooltip:ClearAllPoints()
	GameTooltip:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", 300, 300)
	M.MoveCursor(100, 100)
	M.Frame()
	local _, _, _, x, y = At()
	eq(x, 300, "x kept")
	eq(y, 300, "y kept")
	ok(not ns.Follow.IsFollowing(GameTooltip), "stopped")
end)

Scenario("a new owner, even at the same spot: left alone", function()
	local ns = Boot()
	M.HoverUI(UIFrame())
	local p, rel, rp, x, y = At()
	local other = UIFrame("SomeOtherFrame")
	GameTooltip:SetOwner(other, "ANCHOR_NONE")
	GameTooltip:SetPoint(p, rel, rp, x, y)
	local before = GameTooltip.setPointCount
	M.MoveCursor(100, 100)
	M.Frame()
	eq(GameTooltip.setPointCount, before, "not moved")
	ok(not ns.Follow.IsFollowing(GameTooltip), "stopped")
end)

Scenario("another addon adds a second anchor: left alone", function()
	local ns = Boot()
	M.HoverUI(UIFrame())
	GameTooltip:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMLEFT", 1500, 200)
	local before = GameTooltip.setPointCount
	M.MoveCursor(100, 100)
	M.Frame()
	eq(GameTooltip.setPointCount, before, "not moved")
	eq(GameTooltip:GetNumPoints(), 2, "both anchors kept")
	ok(not ns.Follow.IsFollowing(GameTooltip), "stopped")
end)

Scenario("another addon's hook keeps the corner anchor but takes the tooltip: left alone", function()
	local ns = Boot({ before = function()
		hooksecurefunc("GameTooltip_SetDefaultAnchor", function(tooltip, parent)
			tooltip:SetOwner(parent, "ANCHOR_PRESERVE")
		end)
	end })
	M.HoverUI(UIFrame())
	eq(GameTooltip:GetAnchorType(), "ANCHOR_PRESERVE", "theirs")
	ok(InCorner(), "still on the corner")
	ok(not ns.Follow.IsFollowing(GameTooltip), "not taken over")
end)

Scenario("hidden: stops, and nothing runs every frame", function()
	local ns = Boot()
	M.HoverUI(UIFrame())
	ok(not DriverIdle(), "running")
	GameTooltip:Hide()
	M.Frame()
	ok(not ns.Follow.IsFollowing(GameTooltip), "stopped")
	eq(ns.Follow.Count(), 0, "none")
	ok(DriverIdle(), "idle")
end)

Scenario("a world tooltip fading out keeps following until it hides", function()
	local ns = Boot()
	M.HoverWorld("Murloc")
	M.LeaveWorld()
	ok(GameTooltip.fading, "fading")
	M.MoveCursor(400, 400)
	M.Frame()
	CheckAt("TOPLEFT", 424, 376, "follows while it fades")
	GameTooltip:Hide()
	M.Frame()
	ok(not ns.Follow.IsFollowing(GameTooltip), "stopped once hidden")
end)

Scenario("Leatrix Plus style hook running after ours: it wins", function()
	local ns = Boot()
	hooksecurefunc("GameTooltip_SetDefaultAnchor", function(tooltip, parent)
		tooltip:SetOwner(parent, "ANCHOR_CURSOR")
	end)
	M.HoverWorld("Gnoll")
	local before = GameTooltip.setPointCount
	M.MoveCursor(100, 100)
	M.Run(0.2, 0.016)
	eq(GameTooltip:GetAnchorType(), "ANCHOR_CURSOR", "theirs")
	eq(GameTooltip.setPointCount, before, "not moved by TipTrail")
	ok(not ns.Follow.IsFollowing(GameTooltip), "not following")
end)

Scenario("Leatrix Plus style hook running before ours: TipTrail steps aside", function()
	local ns = Boot({ before = function()
		hooksecurefunc("GameTooltip_SetDefaultAnchor", function(tooltip, parent)
			tooltip:SetOwner(parent, "ANCHOR_CURSOR_RIGHT")
		end)
	end })
	M.HoverWorld("Gnoll")
	eq(GameTooltip:GetAnchorType(), "ANCHOR_CURSOR_RIGHT", "theirs")
	ok(not ns.Follow.IsFollowing(GameTooltip), "never started")
	ok(DriverIdle(), "idle")
end)

Scenario("Leatrix Plus moving tooltips: one note in chat and in the settings window", function()
	local ns = Boot({ leatrix = { TipModEnable = "On", TooltipAnchorMenu = 3 } })
	eq(ChatCount("Leatrix Plus is also moving"), 1, "one chat note")
	eq(TipTrailDB.leatrixWarned, true, "remembered")
	ok(ns.LeatrixMovesTooltips(), "detected")
	ns.Options.Toggle()
	ok(TipTrailOptions:IsShown(), "window open")
	ok(ns.Options.Texts().leatrix:IsShown(), "the note in the window")
	Slash("status")
	ok(ChatCount("Leatrix Plus is moving world tooltips too") == 1, "status says so")
end)

Scenario("Leatrix Plus note: not again, and back after it was turned off", function()
	local ns = Boot({ db = { leatrixWarned = true }, leatrix = { TipModEnable = "On", TooltipAnchorMenu = 2 } })
	eq(ChatCount("Leatrix Plus is also moving"), 0, "not again")
	LeaPlusDB = { TipModEnable = "On", TooltipAnchorMenu = 1 }
	ok(not ns.LeatrixMovesTooltips(), "anchor None: no conflict")
	LeaPlusDB = { TipModEnable = "Off", TooltipAnchorMenu = 2 }
	ok(not ns.LeatrixMovesTooltips(), "enhance tooltip off: no conflict")
	LeaPlusDB = { TipModEnable = "On", TooltipAnchorMenu = "2" }
	ok(not ns.LeatrixMovesTooltips(), "broken value: no conflict")
end)

Scenario("Leatrix Plus not moving tooltips: the flag is cleared", function()
	local ns = Boot({ db = { leatrixWarned = true }, leatrix = { TipModEnable = "On", TooltipAnchorMenu = 1 } })
	eq(TipTrailDB.leatrixWarned, nil, "cleared")
	eq(ChatCount("Leatrix Plus"), 0, "silent")
	ns.Options.Toggle()
	ok(not ns.Options.Texts().leatrix:IsShown(), "no note in the window")
end)

-- ---------------------------------------------------------------------------
-- Which tooltips
-- ---------------------------------------------------------------------------

Scenario("only things in the world", function()
	local ns = Boot()
	ns.SetChoice("scope", "world")
	M.HoverUI(UIFrame())
	ok(InCorner(), "a UI tooltip stays in the corner")
	ok(not ns.Follow.IsFollowing(GameTooltip), "not following")
	M.Frame()
	ok(InCorner(), "still in the corner")
	M.HoverWorld("Defias Thug")
	CheckAt("TOPLEFT", 984, 516, "the world's tooltip follows")
	eq(GameTooltip.lines[1], "Defias Thug", "its text is the game's")
	ok(ns.Follow.IsFollowing(GameTooltip), "following")
	GameTooltip:Hide()
	M.Frame()
	M.HoverWorld("Chest", Enum.WorldCursorAnchorType.Cursor)
	eq(GameTooltip:GetAnchorType(), "ANCHOR_CURSOR", "the game's own cursor anchor left alone")
	ok(not ns.Follow.IsFollowing(GameTooltip), "not following")
	GameTooltip:Hide()
	M.HoverWorld("Nameplate unit", Enum.WorldCursorAnchorType.Nameplate)
	ok(not ns.Follow.IsFollowing(GameTooltip), "nameplate tooltips left alone")
end)

Scenario("every corner tooltip includes the world", function()
	local ns = Boot()
	M.HoverWorld("Riverpaw Gnoll")
	CheckAt("TOPLEFT", 984, 516, "follows")
	local before = GameTooltip.setPointCount
	M.HoverWorld("Chest", Enum.WorldCursorAnchorType.Cursor)
	M.MoveCursor(10, 10)
	M.Frame()
	ok(not ns.Follow.IsFollowing(GameTooltip), "cursor-anchored by the game: left alone")
	eq(GameTooltip:GetAnchorType(), "ANCHOR_CURSOR", "the game's anchor kept")
	eq(GameTooltip.setPointCount, before, "not moved by TipTrail")
end)

Scenario("only the world, on a client without SetWorldCursor", function()
	local ns = Boot({ before = function()
		rawset(GameTooltip, "SetWorldCursor", nil)
	end })
	eq(ns.Follow.HasWorldHook(), false, "no world hook")
	eq(M.hooks, 2, "two hooks: SetDefaultAnchor and the look's")
	ns.SetChoice("scope", "world")
	M.HoverUI(UIFrame())
	ok(not ns.Follow.IsFollowing(GameTooltip), "a frame's tooltip stays")
	GameTooltip_SetDefaultAnchor(GameTooltip, UIParent)
	GameTooltip:Show()
	ok(ns.Follow.IsFollowing(GameTooltip), "one given to the whole screen follows")
end)

Scenario("switching to world only drops a UI tooltip that follows", function()
	local ns = Boot()
	M.HoverUI(UIFrame())
	ok(ns.Follow.IsFollowing(GameTooltip), "following")
	ns.SetChoice("scope", "world")
	ok(not ns.Follow.IsFollowing(GameTooltip), "dropped")
	eq(ns.SetChoice("scope", "nowhere"), false, "unknown scope refused")
end)

Scenario("two tooltips at once", function()
	local ns = Boot()
	local frame = UIFrame()
	GameTooltip_SetDefaultAnchor(EmbeddedItemTooltip, frame)
	EmbeddedItemTooltip:Show()
	M.HoverWorld("Kobold")
	eq(ns.Follow.Count(), 2, "both follow")
	M.MoveCursor(300, 300)
	M.Frame()
	CheckAt("TOPLEFT", 324, 276, "game tooltip", GameTooltip)
	CheckAt("TOPLEFT", 324, 276, "embedded tooltip", EmbeddedItemTooltip)
end)

Scenario("frames that are not tooltips, and forbidden tooltips, are left alone", function()
	local ns = Boot()
	local odd = CreateFrame("Frame", "OddFrame", UIParent)
	odd.SetOwner = function() end
	GameTooltip_SetDefaultAnchor(odd, UIParent)
	eq(ns.Follow.Count(), 0, "not a tooltip")
	EmbeddedItemTooltip.forbidden = true
	GameTooltip_SetDefaultAnchor(EmbeddedItemTooltip, UIFrame())
	eq(ns.Follow.Count(), 0, "forbidden")
	ok(InCorner(EmbeddedItemTooltip), "left in the corner")
end)

Scenario("secret anchoring: left alone", function()
	local ns = Boot()
	M.secretAnchor = true
	M.HoverUI(UIFrame())
	ok(not ns.Follow.IsFollowing(GameTooltip), "not following")
	ok(InCorner(), "in the corner")
	M.secretAnchor = false
	M.HoverUI(UIFrame())
	ok(ns.Follow.IsFollowing(GameTooltip), "following")
	M.secretAnchor = true
	M.Frame()
	ok(not ns.Follow.IsFollowing(GameTooltip), "stops when anchoring turns secret")
end)

Scenario("secret aspects of the tooltip: left alone, no errors", function()
	local ns = Boot()
	local cases = {
		{ "secretShown", "its shown state is secret" },
		{ "secretSecurity", "its security is secret" },
		{ "secretObjectSecrets", "whether its anchoring is secret is secret" },
		{ "secretScale", "its scale is secret" },
		{ "secretType", "its type is secret" },
	}
	for _, case in ipairs(cases) do
		local flag, what = case[1], case[2]
		GameTooltip:Hide()
		M.Frame()
		M.HoverUI(UIFrame())
		ok(ns.Follow.IsFollowing(GameTooltip), what .. ": follows before")
		M[flag] = true
		local before = GameTooltip.setPointCount
		M.MoveCursor(M.cursorX + 37, M.cursorY - 11)
		M.Frame()
		if flag ~= "secretType" then -- the type is only looked at when it starts
			eq(GameTooltip.setPointCount, before, what .. ": not moved")
			ok(not ns.Follow.IsFollowing(GameTooltip), what .. ": stops")
		end
		GameTooltip:Hide()
		M.Frame()
		M.HoverUI(UIFrame())
		M.Frame()
		ok(not ns.Follow.IsFollowing(GameTooltip), what .. ": does not follow")
		if flag ~= "secretShown" then -- it is not shown yet when the game puts it in the corner
			ok(InCorner(), what .. ": left in the corner")
		end
		M[flag] = false
	end
end)

-- ---------------------------------------------------------------------------
-- When it may follow
-- ---------------------------------------------------------------------------

Scenario("combat with following in combat off", function()
	local ns = Boot()
	ns.SetFlag("inCombat", false)
	M.combat = true
	M.HoverUI(UIFrame())
	ok(InCorner(), "in the corner in combat")
	M.combat = false
	M.HoverUI(UIFrame())
	CheckAt("TOPLEFT", 984, 516, "follows out of combat")
	M.combat = true
	M.MoveCursor(100, 100)
	M.Frame()
	CheckAt("TOPLEFT", 984, 516, "left where it was when combat starts")
	ok(not ns.Follow.IsFollowing(GameTooltip), "stopped")
end)

Scenario("combat with following in combat on (the default)", function()
	local ns = Boot()
	M.combat = true
	M.HoverWorld("Hogger")
	CheckAt("TOPLEFT", 984, 516, "follows in combat")
end)

Scenario("turned off", function()
	local ns = Boot()
	ns.SetFlag("enabled", false)
	M.HoverUI(UIFrame())
	ok(InCorner(), "corner")
	ns.SetFlag("enabled", true)
	M.HoverUI(UIFrame())
	ok(ns.Follow.IsFollowing(GameTooltip), "on again")
	ns.SetFlag("enabled", false)
	ok(not ns.Follow.IsFollowing(GameTooltip), "off stops it at once")
	ok(DriverIdle(), "idle")
end)

Scenario("Edit Mode", function()
	local ns = Boot()
	M.editMode = true
	M.HoverUI(UIFrame())
	ok(InCorner(), "left to the game in Edit Mode")
	M.editMode = false
	M.HoverUI(UIFrame())
	ok(ns.Follow.IsFollowing(GameTooltip), "follows after")
end)

-- ---------------------------------------------------------------------------
-- Settings while following
-- ---------------------------------------------------------------------------

Scenario("changing settings while a tooltip follows", function()
	local ns = Boot()
	M.HoverUI(UIFrame())
	ns.SetChoice("side", "TOP")
	M.Frame()
	CheckAt("BOTTOM", 960, 564, "new side next frame")
	M.MoveCursor(700, 500)
	ns.SetChoice("mode", "stay")
	M.MoveCursor(100, 100)
	M.Frame()
	CheckAt("BOTTOM", 700, 524, "stay holds from the cursor at the change")
	ns.SetChoice("mode", "stick")
	M.Frame()
	CheckAt("BOTTOM", 100, 124, "stick picks the cursor up again")
	eq(ns.SetChoice("mode", "hover"), false, "unknown mode refused")
end)

-- ---------------------------------------------------------------------------
-- Errors
-- ---------------------------------------------------------------------------

Scenario("an error while following is caught, logged once and stops only that tooltip", function()
	allowErrors = true
	local ns = Boot()
	M.HoverUI(UIFrame())
	rawset(GameTooltip, "GetEffectiveScale", function() error("boom") end)
	M.Frame()
	ok(not ns.Follow.IsFollowing(GameTooltip), "dropped")
	eq(#TipTrailDB.errors, 1, "logged")
	eq(#M.errors, 1, "handed to the error handler")
	M.HoverUI(UIFrame())
	M.Frame()
	M.HoverUI(UIFrame())
	eq(#TipTrailDB.errors, 1, "the same error is not logged again")
	eq(#M.errors, 1, "nor handed on again")
	rawset(GameTooltip, "GetEffectiveScale", nil)
	M.HoverUI(UIFrame())
	ok(ns.Follow.IsFollowing(GameTooltip), "works again")
	ok(TipTrailDB.errors[1].where == "follow" or TipTrailDB.errors[1].where == "anchor", "where")
	eq(TipTrailDB.errors[1].version, TOC_VERSION, "version recorded")
end)

-- ---------------------------------------------------------------------------
-- Slash commands
-- ---------------------------------------------------------------------------

Scenario("slash commands", function()
	local ns = Boot()
	local s = TipTrailDB.settings
	Slash("off")
	eq(s.enabled, false, "off")
	Slash("on")
	eq(s.enabled, true, "on")
	Slash("glide")
	eq(s.mode, "glide", "glide")
	Slash("stay")
	eq(s.mode, "stay", "stay")
	Slash("mode stick")
	eq(s.mode, "stick", "mode stick")
	Slash("mode float")
	eq(s.mode, "stick", "mode refused")
	ok(string.find(LastChat(), "Use", 1, true), "says how")
	Slash("side tl")
	eq(s.side, "TOPLEFT", "side tl")
	Slash("side bottom right")
	eq(s.side, "BOTTOMRIGHT", "side with a space")
	Slash("side Top-Right")
	eq(s.side, "TOPRIGHT", "side with a dash and capitals")
	Slash("side nowhere")
	eq(s.side, "TOPRIGHT", "side refused")
	Slash("flip off")
	eq(s.flip, false, "flip off")
	Slash("flip maybe")
	eq(s.flip, false, "flip refused")
	Slash("flip on")
	eq(s.flip, true, "flip on")
	Slash("distance 30")
	eq(s.distance, 30, "distance")
	Slash("distance 81")
	eq(s.distance, 30, "too far refused")
	Slash("distance -1")
	eq(s.distance, 30, "negative refused")
	Slash("distance x")
	eq(s.distance, 30, "word refused")
	Slash("only world")
	eq(s.scope, "world", "world")
	Slash("only everything")
	eq(s.scope, "all", "everything")
	Slash("only some")
	eq(s.scope, "all", "refused")
	Slash("combat off")
	eq(s.inCombat, false, "combat off")
	Slash("combat on")
	eq(s.inCombat, true, "combat on")
	Slash("minimap off")
	eq(TipTrailDB.minimap.hide, true, "minimap hidden")
	ok(not TipTrailMinimapButton:IsShown(), "button hidden")
	Slash("minimap on")
	ok(TipTrailMinimapButton:IsShown(), "button shown")
	local before = #M.chat
	Slash("status")
	ok(#M.chat >= before + 4, "status lines")
	ok(ChatCount("How: Stick to the cursor") == 1, "status says how")
	Slash("help")
	ok(ChatCount("/trail reset") >= 1, "help")
	Slash("dance")
	ok(ChatCount("unknown command \"dance\"") == 1, "unknown")
	Slash("  STATUS  ")
	ok(ChatCount("How: Stick to the cursor") == 2, "case and spaces")
	ns.Options.Toggle()
	ok(TipTrailOptions:IsShown(), "window open")
	Slash("")
	ok(not TipTrailOptions:IsShown(), "/trail toggles the window")
end)

Scenario("reset puts everything back", function()
	local ns = Boot()
	Slash("glide")
	Slash("side left")
	Slash("flip off")
	Slash("distance 3")
	Slash("only world")
	Slash("combat off")
	Slash("off")
	Slash("minimap off")
	TipTrailDB.minimap.angle = 10
	Slash("reset")
	local s = TipTrailDB.settings
	eq(s.mode, "stick", "mode")
	eq(s.side, "BOTTOMRIGHT", "side")
	eq(s.flip, true, "flip")
	eq(s.distance, 24, "distance")
	eq(s.scope, "all", "scope")
	eq(s.inCombat, true, "combat")
	eq(s.enabled, true, "enabled")
	eq(TipTrailDB.minimap.angle, 145, "angle")
	eq(TipTrailDB.minimap.hide, false, "shown")
	ok(TipTrailMinimapButton:IsShown(), "button shown")
	ok(string.find(LastChat(), "back to how it came", 1, true), "said so")
end)

Scenario("slash before login does nothing", function()
	local ns = M.LoadAddon(ADDON_NAME, ADDON_FILES)
	SlashCmdList.TIPTRAIL("off")
	eq(#M.chat, 0, "silent")
	M.Start(ADDON_NAME)
	eq(TipTrailDB.settings.enabled, true, "not changed")
end)

-- ---------------------------------------------------------------------------
-- Helpers for the window, the look and the gatherer
-- ---------------------------------------------------------------------------

local function Wait(seconds) M.Run(seconds, 0.05) end

-- The settings window, opened.
local function Window(ns)
	if not ns.Options.IsShown() then ns.Options.Toggle() end
	return ns.Options.Controls()
end

local function Tooltip(tip)
	return table.concat((tip or GameTooltip).lines or {}, "\n")
end

-- The gatherer lines on the tooltip: { left, right } after the game's own.
local function Doubles(tip)
	local list = {}
	local t = tip or GameTooltip
	for i = 1, #(t.lines or {}) do
		local d = t.doubles and t.doubles[i]
		if d then list[#list + 1] = d end
	end
	return list
end

local function Center(tip) return (tip or GameTooltip).NineSlice.center end
local function Border(tip) return (tip or GameTooltip).NineSlice.border end
local function SameColor(a, b, msg)
	for i = 1, 4 do
		near(a[i], b[i], 1e-6, (msg or "color") .. " [" .. i .. "]")
	end
end

-- A creature: its unit data for M.units (a fresh GUID for each spawn).
local function Mob(id, name, level, ctype)
	return { guid = M.CreatureGUID(id), name = name or ("Creature " .. id), level = level or 10, ctype = ctype or 1 }
end

-- Skins one creature: it is the target, the spell is cast on it, the loot opens.
-- items: { { id, name, qty, quality } }.
local function Skin(mob, items, opts)
	opts = opts or {}
	M.units.target = mob
	M.CastSent(opts.spell or 8613, mob.name)
	Wait(opts.wait or 2)
	local slots = {}
	for _, it in ipairs(items) do
		slots[#slots + 1] = { id = it[1], name = it[2], qty = it[3] or 1, quality = it[4] or 1, icon = 1000 + it[1], source = mob.guid }
	end
	M.Loot({ slots = slots })
	M.units.target = nil
end

-- Gathers a vein or an herb by its name.
local function Gather(spell, node, items, guid)
	guid = guid or M.ObjectGUID(1731) -- every slot from the one vein
	M.CastSent(spell, node)
	Wait(2)
	local slots = {}
	for _, it in ipairs(items) do
		slots[#slots + 1] = { id = it[1], name = it[2], qty = it[3] or 1, source = guid }
	end
	M.Loot({ slots = slots })
end

-- Fishes once: cast, wait for the bite, point at the bobber, loot. source: the
-- loot's source (a pool's GUID, or the bobber's for open water).
local function Fish(source, items, opts)
	opts = opts or {}
	if opts.poolName then M.HoverObject(opts.poolName, opts.poolGuid) end
	M.CastSent(7620, nil)
	Wait(opts.wait or 8)
	if opts.bobber ~= false then
		M.HoverObject(opts.bobberName or "Fishing Bobber", nil)
		Wait(0.5)
	end
	local slots = {}
	for _, it in ipairs(items) do
		slots[#slots + 1] = { id = it[1], name = it[2], qty = it[3] or 1, source = source }
	end
	M.Loot({ fishing = true, slots = slots })
	M.LeaveAll()
end

local LEATHER = { 2318, "Light Leather" }
local HIDE = { 783, "Light Hide" }
local SCRAPS = { 2934, "Ruined Leather Scraps", 1, 0 }

-- ---------------------------------------------------------------------------
-- Settings window
-- ---------------------------------------------------------------------------

Scenario("window: the game's newer look, three tabs", function()
	local ns = Boot()
	ok(ns.Options.Toggle(), "opens")
	ok(TipTrailOptions:IsShown(), "shown")
	eq(TipTrailOptions.TitleContainer.TitleText.text, "TipTrail", "title")
	local found = false
	for _, n in ipairs(UISpecialFrames) do if n == "TipTrailOptions" then found = true end end
	ok(found, "Escape closes it")
	local m = ns.Options.modern
	ok(m.frame and m.tabs and m.slider and m.dropdown and m.checkbox, "the newer templates used")
	eq(TipTrailOptions.PortraitContainer.portrait.texture, ns.ICON, "the icon in the portrait")
	eq(ns.Options.Texts().version.text, "v" .. TOC_VERSION, "version")
	eq(ns.Options.Texts().master.text, "Following: ON", "the switch says ON")
	local tabs = ns.Options.Tabs()
	eq(#tabs.system.tabs, 3, "three tabs")
	eq(tabs.system.tabs[1].label, "Following", "first tab")
	eq(tabs.system.tabs[2].label, "Look", "second tab")
	eq(tabs.system.tabs[3].label, "Loot", "third tab")
	eq(ns.Options.tab, 1, "Following first")
	tabs.system.tabs[3]:Click()
	eq(ns.Options.tab, 3, "a click on a tab shows its page")
	ok(not tabs.system.tabs[3]:IsEnabled() and tabs.system.tabs[1]:IsEnabled(), "the chosen tab is the one pressed")
	local controls = ns.Options.Controls()
	ok(controls.gatherer:IsVisible() and not controls.mode:IsVisible(), "only that page shows")
	ns.Options.SelectTab(2)
	ok(controls.preset:IsVisible(), "Look page")
	TipTrailOptions.CloseButton:Click()
	ok(not TipTrailOptions:IsShown(), "the close button hides it (not through the game's panel code)")
end)

Scenario("window: Following page, every control both ways, and following slash changes", function()
	local ns = Boot()
	local controls = Window(ns)
	local s = TipTrailDB.settings

	eq(controls.mode.text, "Stick", "the dropdown says Stick")
	M.PickMenu(controls.mode, "Glide")
	eq(s.mode, "glide", "glide chosen")
	eq(controls.mode.text, "Glide", "shown")
	Slash("stay")
	eq(controls.mode.text, "Stay", "follows a slash change")

	local cells = controls.side.cells
	local n = 0
	for _ in pairs(cells) do n = n + 1 end
	eq(n, 8, "eight sides")
	eq(cells.BOTTOMRIGHT.fill.color[1], 1, "chosen side gold")
	eq(controls.side.text.text, "Sits below, to the right of the cursor", "says where")
	cells.TOP:Click()
	eq(s.side, "TOP", "side chosen")
	eq(cells.TOP.fill.color[1], 1, "now gold")
	ok(cells.BOTTOMRIGHT.fill.color[1] < 0.5, "old one dark")
	local _, _, _, x1 = cells.TOPLEFT:GetPoint(1)
	local _, _, _, x2 = cells.TOP:GetPoint(1)
	local _, _, _, x3 = cells.TOPRIGHT:GetPoint(1)
	ok(x1 < x2 and x2 < x3, "laid out left to right")
	local _, _, _, _, yTop = cells.TOP:GetPoint(1)
	local _, _, _, _, yBottom = cells.BOTTOM:GetPoint(1)
	ok(yBottom < yTop, "top row above the bottom row")
	Slash("side br")
	eq(cells.BOTTOMRIGHT.fill.color[1], 1, "follows a slash change")

	ok(controls.flip.mark:IsShown(), "flip ticked")
	controls.flip:Click()
	eq(s.flip, false, "flip off")
	ok(not controls.flip.mark:IsShown(), "unticked at once")

	local slider = controls.distance
	eq(slider:GetValue(), 24, "slider shows the distance")
	eq(slider.RightText.text, "24 px", "its value")
	slider:SetValue(40)
	eq(s.distance, 40, "slider sets it")
	eq(slider.RightText.text, "40 px", "and says it")
	Slash("distance 12")
	eq(slider:GetValue(), 12, "follows a slash change")

	eq(controls.scope.text, "Every corner tooltip", "scope")
	M.PickMenu(controls.scope, "Only the world")
	eq(s.scope, "world", "world chosen")

	controls.inCombat:Click()
	eq(s.inCombat, false, "combat off")

	controls.minimap:Click()
	eq(TipTrailDB.minimap.hide, true, "button hidden")
	ok(not TipTrailMinimapButton:IsShown(), "gone")
	controls.minimap:Click()
	ok(TipTrailMinimapButton:IsShown(), "back")

	controls.enabled:Click()
	eq(s.enabled, false, "the switch")
	eq(ns.Options.Texts().master.text, "Following: OFF", "says OFF")
	local r, g = ns.Options.Texts().master:GetTextColor()
	ok(r > 0.9 and g < 0.5, "in red")
	Slash("on")
	eq(ns.Options.Texts().master.text, "Following: ON", "follows /trail on")
	ok(controls.enabled.mark:IsShown(), "ticked")
end)

Scenario("window: Look page, every control both ways", function()
	local ns = Boot()
	local controls = Window(ns)
	ns.Options.SelectTab(2)
	local s = TipTrailDB.settings
	eq(controls.preset.text, "Default", "preset Default")
	eq(ns.Options.Texts().presetNote.text, "the game's own look, nothing added", "its note")
	M.PickMenu(controls.preset, "Dark")
	eq(s.preset, "dark", "Dark chosen")
	eq(s.styled, true, "own colors on")
	ok(controls.styled.mark:IsShown(), "ticked")

	controls.background:Click()
	ok(ColorPickerFrame:IsShown(), "the game's color picker opens")
	M.PickColor(0.5, 0.25, 0.125)
	near(s.background[1], 0.5, 1e-9, "red")
	near(s.background[2], 0.25, 1e-9, "green")
	near(s.background[3], 0.125, 1e-9, "blue")
	near(s.background[4], 0.92, 1e-9, "opacity kept")
	eq(s.preset, "custom", "a change makes it Custom")
	eq(controls.preset.text, "Custom", "the dropdown says Custom")
	eq(controls.background.caption.text, "#804020", "the swatch says its color")
	M.CancelColor()
	near(s.background[1], 0.02, 1e-9, "cancel puts the old color back")
	eq(s.preset, "dark", "and the preset matches again")

	controls.backgroundOpacity:SetValue(50)
	near(s.background[4], 0.5, 1e-9, "background opacity")
	eq(controls.backgroundOpacity.RightText.text, "50%", "says it")
	controls.border:Click()
	M.PickColor(1, 0, 0)
	eq(s.border[1], 1, "border red")
	controls.borderOpacity:SetValue(25)
	near(s.border[4], 0.25, 1e-9, "border opacity")
	Slash("background opacity 80")
	eq(controls.backgroundOpacity:GetValue(), 80, "follows a slash change")

	controls.styled:Click()
	eq(s.styled, false, "own colors off")
	local rows = ns.Options.Rows()
	local dimmed = 0
	for _, row in ipairs(rows) do
		if row.dimWhen then
			local c = row.text.textColor
			ok(c[1] == 0.5 and c[2] == 0.5, row.title .. ": grey while own colors is off")
			dimmed = dimmed + 1
		end
	end
	eq(dimmed, 4, "four color rows")
	controls.styled:Click()
	for _, row in ipairs(rows) do
		if row.dimWhen then
			ok(row.text.textColor[1] == 1, row.title .. ": gold again")
		end
	end
	M.PickMenu(controls.preset, "Default")
	eq(s.preset, "default", "back to Default")
	eq(s.styled, false, "the game's look")
end)

Scenario("window: Gatherer page: ticks, counts, Forget in two clicks", function()
	local ns = Boot()
	local controls, buttons = Window(ns)
	ns.Options.SelectTab(3)
	local _, learnedRows = ns.Options.Rows()
	eq(learnedRows.mobs.value.text, "none yet", "nothing learned")
	ok(not buttons.forget:IsEnabled(), "nothing to forget")
	controls.gatherer:Click()
	eq(ns.settings.gatherer, true, "show what drops")
	eq(ns.settings.preset, "custom", "custom: gatherer lines on the game's look")
	controls.learn:Click()
	eq(ns.settings.learn, false, "learning off")
	controls.learn:Click()
	Skin(Mob(1, "Wolf"), { LEATHER })
	Skin(Mob(1, "Wolf"), { LEATHER, HIDE })
	Fish(M.ObjectGUID(180682), { { 6358, "Oily Blackmouth" } }, { poolName = "Oily Blackmouth School" })
	eq(learnedRows.mobs.value.text, "1 kind, 2 skins", "creatures counted, while the window is open")
	eq(learnedRows.pools.value.text, "1 pool, 1 catch", "pools")
	eq(learnedRows.nodes.value.text, "none yet", "veins")
	ok(buttons.forget:IsEnabled(), "something to forget")
	buttons.forget:Click()
	eq(buttons.forget:GetText(), "Click again", "first click arms it")
	eq(ns.Learn.Totals().skins, 2, "nothing forgotten yet")
	Wait(6)
	eq(buttons.forget:GetText(), "Forget", "disarmed after 5 s")
	buttons.forget:Click()
	buttons.forget:Click()
	eq(ns.Learn.Totals().skins, 0, "two clicks forget")
	eq(learnedRows.mobs.value.text, "none yet", "counts back to none")
	ok(ChatCount("everything learned is forgotten") == 1, "said so")
	ok(string.find(ns.Options.Texts().keep.text, "kept through every update", 1, true) ~= nil, "the window says it is kept through updates")
end)

Scenario("window: hover lights a row and explains it", function()
	local ns = Boot()
	local controls = Window(ns)
	local rows = ns.Options.Rows()
	local flipRow
	for _, row in ipairs(rows) do if row.title == "Flip at the screen's edges" then flipRow = row end end
	M.Hover(flipRow)
	ns.Options.UpdateHover()
	ok(flipRow.hover:IsShown(), "lit")
	eq(GameTooltip.lines[1], "Flip at the screen's edges", "its tooltip")
	ok(string.find(Tooltip(), "other side of the cursor", 1, true) ~= nil, "explained")
	ok(not ns.Follow.IsFollowing(GameTooltip), "a row's own tooltip is not moved")
	ns.Options.SelectTab(2)
	local bgRow
	for _, row in ipairs(rows) do if row.title == "Background" then bgRow = row end end
	M.Hover(bgRow)
	ns.Options.UpdateHover()
	ok(string.find(Tooltip(), "Own colors is off", 1, true) ~= nil, "a grey row says why")
	M.Unhover()
	ns.Options.UpdateHover()
	ok(not bgRow.hover:IsShown(), "off again")
end)

Scenario("window: older client", function()
	local ns = Boot({ before = M.UseLegacyClient })
	local controls, buttons = Window(ns)
	local m = ns.Options.modern
	ok(not m.frame and not m.tabs and not m.slider and not m.dropdown and not m.checkbox, "every fallback")
	ok(TipTrailOptions:IsShown(), "opens")
	buttons.tab2:Click()
	eq(ns.Options.tab, 2, "plain tab buttons")
	ok(not buttons.tab2:IsEnabled(), "the chosen one pressed")
	local s = ns.settings
	controls.mode:Click()
	eq(s.mode, "glide", "a button goes round the choices")
	eq(controls.mode:GetText(), "Glide", "and says it")
	controls.preset:Click()
	eq(s.preset, "gatherer", "preset button")
	controls.preset:Click()
	controls.preset:Click()
	controls.preset:Click()
	eq(s.preset, "default", "round to the first")
	controls.distance:SetValue(33)
	eq(s.distance, 33, "older slider")
	eq(controls.distance.valueText.text, "33 px", "its value text")
	controls.flip:Click()
	eq(s.flip, false, "older tick box")
	ok(not controls.flip:GetChecked(), "and shows it")
	controls.enabled:Click()
	eq(s.enabled, false, "master")
end)

-- About how wide a line of text is in the game's fonts (a little more than the
-- real width, so a name that is close to its room fails here first).
local CHAR_WIDTH = { GameFontHighlightLarge = 8, GameFontNormal = 6.6, GameFontHighlight = 6.6 }
local function TextWidth(fontString)
	return #(fontString:GetText() or "") * (CHAR_WIDTH[fontString.font] or 6.6)
end

local function LayoutFits(ns, label)
	Window(ns)
	local used, room = ns.Options.Layout()
	eq(#used, 3, label .. ": three pages")
	for i, h in ipairs(used) do
		ok(h + 6 <= room, string.format("%s page %d: %d of %d", label, i, h, room))
	end
	local cut = {}
	for _, row in ipairs(ns.Options.Rows()) do
		if TextWidth(row.text) > row.text:GetWidth() then
			cut[#cut + 1] = string.format("%s (%d of %d)", row.text:GetText(), TextWidth(row.text), row.text:GetWidth())
		end
	end
	ok(#cut == 0, label .. ": every name has room: " .. table.concat(cut, ", "))
end

Scenario("window: everything fits, newer and older look", function()
	LayoutFits(Boot(), "newer")
	LayoutFits(Boot({ before = M.UseLegacyClient }), "older")
	LayoutFits(Boot({ leatrix = { TipModEnable = "On", TooltipAnchorMenu = 3 } }), "with the Leatrix note")
end)

Scenario("window: the try-it box", function()
	local ns = Boot()
	local _, buttons = Window(ns)
	local box = buttons.try
	ok(box, "box")
	eq(box.label.text, "Point here to try it", "its words")
	M.MoveCursor(800, 400)
	box.scripts.OnEnter(box)
	ok(GameTooltip:IsShown(), "tooltip shown")
	eq(GameTooltip:GetOwner(), box, "owned by the box")
	CheckAt("TOPLEFT", 824, 376, "follows like any corner tooltip")
	M.MoveCursor(820, 410)
	M.Frame()
	CheckAt("TOPLEFT", 844, 386, "and keeps following")
	ok(string.find(Tooltip(), "Skinning", 1, true) == nil, "no gatherer sample while its lines are off")
	box.scripts.OnLeave(box)
	ok(not GameTooltip:IsShown(), "hidden")
	Slash("preset gatherer")
	box.scripts.OnEnter(box)
	ok(string.find(Tooltip(), "Light Leather", 1, true) ~= nil, "the Gatherer preset: a sample of its lines")
	ok(string.find(Tooltip(), "a sample", 1, true) ~= nil, "said to be a sample")
	SameColor(Center(), TipTrailDB.settings.background, "and the preset's colors")
	box.scripts.OnLeave(box)
	Slash("only world")
	box.scripts.OnEnter(box)
	ok(InCorner(), "world only: in the corner")
	ok(string.find(Tooltip(), "stays in the corner", 1, true) ~= nil, "and the tooltip says why")
	box.scripts.OnLeave(box)
end)

Scenario("window: cannot be built: says so", function()
	local ns = Boot()
	local real = CreateFrame
	CreateFrame = function(kind, name, parent, template)
		if template == "DefaultPanelTemplate" or template == "ButtonFrameTemplate" then error("no such template") end
		return real(kind, name, parent, template)
	end
	allowErrors = true
	eq(ns.Options.Toggle(), false, "refused")
	ok(ChatCount("could not be built") == 1, "said so")
	ok(ChatCount("/trail help") >= 1, "points at the commands")
	CreateFrame = real
	eq(#TipTrailDB.errors, 1, "logged")
	eq(ns.Options.Toggle(), false, "still refused, no second try")
end)

-- ---------------------------------------------------------------------------
-- Minimap button and icon
-- ---------------------------------------------------------------------------

Scenario("minimap button", function()
	local ns = Boot()
	local b = TipTrailMinimapButton
	ok(b, "exists")
	ok(b:GetParent() == Minimap, "on the minimap")
	eq(b.displayName, "TipTrail", "label for button collectors")
	ok(b:IsObjectType("Button") and b.scripts.OnClick, "takes clicks")
	eq(TipTrailDB.minimap.angle, 145, "at 145 degrees")
	b.scripts.OnEnter(b)
	ok(GameTooltip:IsShown(), "tooltip")
	eq(GameTooltip.lines[1], "TipTrail", "tooltip title")
	ok(string.find(Tooltip(), "Following: ON", 1, true) ~= nil, "says ON")
	ok(string.find(Tooltip(), "Preset: Default", 1, true) ~= nil, "names the preset")
	ok(not ns.Follow.IsFollowing(GameTooltip), "its own tooltip is not moved")
	b.scripts.OnLeave(b)
	b:Click("LeftButton")
	ok(TipTrailOptions and TipTrailOptions:IsShown(), "click: settings")
	b:Click("LeftButton")
	ok(not TipTrailOptions:IsShown(), "click again: closed")
	b:Click("RightButton")
	eq(TipTrailDB.settings.enabled, false, "right-click: off")
	ok(b.icon:IsDesaturated(), "grey when off")
	eq(b.icon:GetAlpha(), 0.45, "dimmed when off")
	ok(b.border:IsDesaturated(), "grey rim when off")
	ok(string.find(LastChat(), "off", 1, true), "said so")
	b.scripts.OnEnter(b)
	ok(string.find(Tooltip(), "Following: OFF", 1, true) ~= nil, "says OFF")
	ok(string.find(Tooltip(), "Right-click|r to turn following on", 1, true) ~= nil, "offers to turn it on")
	b.scripts.OnLeave(b)
	b:Click("RightButton")
	eq(TipTrailDB.settings.enabled, true, "right-click: on")
	ok(not b.icon:IsDesaturated() and b.icon:GetAlpha() == 1, "full color when on")
	Boot({ db = { settings = { enabled = false } } })
	ok(TipTrailMinimapButton.icon:IsDesaturated(), "off at login: shown off")
end)

Scenario("minimap button hidden at login stays hidden; a dragged place is kept", function()
	Boot({ db = { minimap = { angle = 30, hide = true } } })
	ok(not TipTrailMinimapButton:IsShown(), "hidden")
	eq(TipTrailDB.minimap.angle, 30, "angle kept")
	Boot({ db = { minimap = { angle = 0 / 0 } } })
	eq(TipTrailDB.minimap.angle, 145, "NaN: the default")
end)

Scenario("TipTrail's own icon: addon list, minimap button, window", function()
	local ns = Boot()
	local path = "Interface\\AddOns\\TipTrail\\Media\\TipTrail"
	eq(ns.ICON, path, "the icon's path, in the addon's own folder")
	local button = TipTrailMinimapButton
	eq(button.icon.texture, path, "the minimap button shows it")
	eq(button.border:GetWidth(), 50, "the newer minimap: the ring art at 50 px")
	local point, relativeTo, relativePoint, x, y = button.icon:GetPoint(1)
	ok(point == "CENTER" and relativeTo == button and relativePoint == "TOPLEFT", "placed from the button's corner")
	near(x, 50 * 0.3125, 0.01, "31% across the ring art")
	near(y, -50 * 0.297, 0.01, "30% down it")
	eq(button.icon:GetNumMaskTextures(), 1, "cut round")
	eq(button.icon.masks[1].texture, "Interface\\CharacterFrame\\TempPortraitAlphaMask", "by the game's round mask")
	Window(ns)
	local c = TipTrailOptions.PortraitContainer.portrait.texCoord
	local left, right, top, bottom = c[1], c[2], c[3], c[4]
	near((0.5 - left) / (right - left) * 62, 31, 0.01, "portrait: across, the opening's middle")
	near((0.5 - top) / (bottom - top) * 62, 29, 0.01, "portrait: down, the opening's middle")
end)

Scenario("one spelling, TipTrail; /trail and /tiptrail only", function()
	local ns = Boot()
	eq(ns.title, "TipTrail", "the title")
	eq(SLASH_TIPTRAIL1, "/trail", "/trail")
	eq(SLASH_TIPTRAIL2, "/tiptrail", "/tiptrail")
	eq(rawget(_G, "SLASH_TIPTRAIL3"), nil, "no third")
	Slash("help")
	Slash("status")
	Slash("debug")
	Slash("learned")
	Window(ns)
	TipTrailMinimapButton.scripts.OnEnter(TipTrailMinimapButton)
	local said = table.concat(M.chat, "\n") .. "\n" .. Tooltip() .. "\n" .. tostring(TipTrailOptions.TitleContainer.TitleText.text)
	ok(string.find(said, "Tip Trail", 1, true) == nil, "no \"Tip Trail\" with a space")
	ok(string.find(said, "Tag Along", 1, true) == nil and string.find(said, "/tag ", 1, true) == nil, "nothing of the old name")
	ok(string.find(said, "TipTrail", 1, true) ~= nil, "TipTrail is named")
	ok(ChatCount("|cffffd100/trail stick|r") == 1, "help shows /trail in its lines")
	-- No bare "|" in what is said (it starts the game's escape codes).
	for _, line in ipairs(M.chat) do
		local stripped = string.gsub(string.gsub(string.gsub(line, "||", ""), "|c%x%x%x%x%x%x%x%x", ""), "|r", "")
		ok(string.find(stripped, "|", 1, true) == nil, "no stray | in: " .. line)
	end
end)

-- ---------------------------------------------------------------------------
-- The look
-- ---------------------------------------------------------------------------

Scenario("look: off by default: the game's own colors, untouched", function()
	local ns = Boot()
	eq(TipTrailDB.settings.preset, "default", "Default preset")
	eq(TipTrailDB.settings.styled, false, "own colors off")
	SameColor(Center(), M.GAME_CENTER, "background")
	SameColor(Border(), M.GAME_BORDER, "border")
	M.HoverUI(UIFrame())
	GameTooltip:Hide()
	SameColor(Center(), M.GAME_CENTER, "after a show and hide")
	eq(ns.Look.IsHooked(), true, "the style hook is in place")
end)

Scenario("look: your colors go on at once and after every hide; off puts the game's back", function()
	local ns = Boot()
	Slash("look on")
	local s = TipTrailDB.settings
	SameColor(Center(), s.background, "background at once")
	SameColor(Border(), s.border, "border at once")
	ok(ns.Look.IsPainted(GameTooltip), "colored")
	M.HoverUI(UIFrame())
	SameColor(Center(), s.background, "while shown")
	GameTooltip:Hide()
	eq(GameTooltip.styledAs, nil, "the game restyled it on hiding")
	SameColor(Center(), s.background, "colored again after the game's restyle")
	M.HoverWorld("Kobold")
	SameColor(Center(), s.background, "a world tooltip too")
	Slash("background #336699")
	near(Center()[1], 0x33 / 255, 1e-9, "a new color shows at once")
	Slash("border opacity 40")
	near(Border()[4], 0.4, 1e-9, "the border's opacity too")
	Slash("background opacity 70")
	near(Center()[4], 0.7, 1e-9, "the background's")
	Slash("look off")
	SameColor(Center(), M.GAME_CENTER, "the game's background back at once")
	SameColor(Border(), M.GAME_BORDER, "and its border")
	ok(not ns.Look.IsPainted(GameTooltip), "not colored")
	GameTooltip:Hide()
	SameColor(Center(), M.GAME_CENTER, "and stays the game's")
end)

Scenario("look: a special style for an item is left as the game has it", function()
	local ns = Boot()
	Slash("preset dark")
	M.ShowSpecialItem(UIFrame())
	SameColor(Center(), M.SPECIAL_CENTER, "the item's own style kept")
	Slash("preset glass")
	Slash("background #ff0000")
	SameColor(Center(), M.SPECIAL_CENTER, "kept through changes to the look while it shows")
	GameTooltip:Hide()
	SameColor(Center(), TipTrailDB.settings.background, "yours again after it hides")
end)

Scenario("look: the comparisons and the item link's tooltip too; an embedded one never", function()
	Boot()
	Slash("preset glass")
	local s = TipTrailDB.settings
	for _, name in ipairs({ "ShoppingTooltip1", "ShoppingTooltip2", "ItemRefTooltip" }) do
		SameColor(Center(_G[name]), s.background, name)
		_G[name]:Show()
		_G[name]:Hide()
		SameColor(Center(_G[name]), s.background, name .. " after it hides")
	end
	SameColor(Center(EmbeddedItemTooltip), M.GAME_CENTER, "embedded: left alone")
end)

Scenario("look: a forbidden tooltip is never touched", function()
	Boot({ before = function() ShoppingTooltip1.forbidden = true end })
	Slash("look on")
	SameColor(Center(ShoppingTooltip1), M.GAME_CENTER, "forbidden: left alone")
	ShoppingTooltip1:Show()
	ShoppingTooltip1:Hide()
	SameColor(Center(ShoppingTooltip1), M.GAME_CENTER, "nor after the game restyles it")
	SameColor(Center(), TipTrailDB.settings.background, "the others colored")
end)

Scenario("look: another addon's tooltip, styled by the game's function, is left alone", function()
	Boot()
	Slash("look on")
	local other = CreateFrame("GameTooltip", "SomeAddonTooltip", UIParent)
	other.NineSlice = GameTooltip.NineSlice.parent == GameTooltip and CreateFrame("Frame", nil, other) or nil
	local slice = other.NineSlice
	function slice:SetCenterColor(r, g, b, a) self.center = { r, g, b, a or 1 } end
	function slice:GetCenterColor() return unpack(self.center) end
	function slice:SetBorderColor(r, g, b, a) self.border = { r, g, b, a or 1 } end
	function slice:GetBorderColor() return unpack(self.border) end
	SharedTooltip_SetBackdropStyle(other, nil)
	SameColor(other.NineSlice.center, M.GAME_CENTER, "not ours: the game's")
end)

Scenario("look: a client without the game's style function: colored at start, no error", function()
	local ns = Boot({ db = { settings = { styled = true } }, before = function() SharedTooltip_SetBackdropStyle = nil end })
	eq(ns.Look.IsHooked(), false, "no hook")
	SameColor(Center(), TipTrailDB.settings.background, "colored all the same")
end)

Scenario("look: colors and opacity are checked and kept in range", function()
	local ns = Boot()
	local s = TipTrailDB.settings
	eq(ns.SetColor("background", 2, -1, 0.5), true, "out of range is clamped")
	eq(s.background[1], 1, "red at most 1")
	eq(s.background[2], 0, "green at least 0")
	eq(ns.SetColor("background", 0 / 0, 0, 0), false, "NaN refused")
	eq(ns.SetColor("text", 1, 1, 1), false, "not a color of the look")
	eq(ns.SetOpacity("border", 1.5), true, "opacity clamped")
	eq(s.border[4], 1, "at most 1")
	eq(ns.SetOpacity("border", "lots"), false, "a word refused")
	Slash("background #12")
	ok(string.find(LastChat(), "Give a color as", 1, true) ~= nil, "a bad color says how")
	Slash("border opacity 120")
	ok(string.find(LastChat(), "from 0 (see-through) to 100 (solid)", 1, true) ~= nil, "a bad opacity says how")
	Slash("background #0a0b0c")
	ok(string.find(LastChat(), "Own colors are off", 1, true) ~= nil, "says the colors do not show while own colors is off")
end)

-- ---------------------------------------------------------------------------
-- Presets
-- ---------------------------------------------------------------------------

Scenario("presets: each sets the look and the gatherer lines; a change makes it Custom; back matches again", function()
	local ns = Boot()
	local s = TipTrailDB.settings
	local P = ns.Look.PRESETS
	for _, word in ipairs({ "gatherer", "dark", "glass", "default" }) do
		eq(ns.SetPreset(word), true, word)
		eq(s.preset, word, word .. " chosen")
		eq(s.styled, P[word].styled, word .. " colors")
		eq(s.gatherer, P[word].gatherer, word .. " gatherer lines")
		if P[word].background then
			SameColor(s.background, P[word].background, word .. " background")
			SameColor(s.border, P[word].border, word .. " border")
			SameColor(Center(), P[word].background, word .. " on the tooltip")
		else
			SameColor(Center(), M.GAME_CENTER, word .. ": the game's look")
		end
	end
	eq(ns.SetPreset("custom"), false, "Custom is not one to pick")
	eq(ns.SetPreset("neon"), false, "an unknown one refused")
	ns.SetPreset("gatherer")
	ns.SetFlag("gatherer", false)
	eq(s.preset, "custom", "Gatherer without its lines is Custom")
	ns.SetFlag("gatherer", true)
	eq(s.preset, "gatherer", "with them again: Gatherer")
	ns.SetColor("border", 0, 0, 1)
	eq(s.preset, "custom", "another border: Custom")
	ns.SetPreset("gatherer")
	ns.SetOpacity("background", 0.3)
	eq(s.preset, "custom", "another opacity: Custom")
	ns.SetPreset("default")
	eq(s.styled, false, "Default: the game's look")
	near(s.background[4], 0.3, 1e-9, "your colors are kept for later")
	ns.SetFlag("styled", true)
	eq(s.preset, "custom", "own colors back on: your Custom colors")
	near(Center()[4], 0.3, 1e-9, "shown")
end)

Scenario("presets: /trail preset, and a saved preset that no longer matches is corrected", function()
	local ns = Boot()
	Slash("preset Gatherer")
	eq(TipTrailDB.settings.preset, "gatherer", "case does not matter")
	ok(string.find(LastChat(), "preset: Gatherer", 1, true) ~= nil, "said")
	Slash("preset custom")
	eq(TipTrailDB.settings.preset, "gatherer", "custom refused")
	ok(string.find(LastChat(), "default, gatherer, dark or glass", 1, true) ~= nil, "says which")
	Slash("preset")
	ok(string.find(LastChat(), "the preset is Gatherer", 1, true) ~= nil, "no word: says the preset")
	Boot({ db = { settings = { preset = "dark", styled = false, gatherer = false } } })
	eq(TipTrailDB.settings.preset, "default", "settings of Default saved as Dark: Default")
	Boot({ db = { settings = { preset = "glass", styled = true, background = { 0.1, 0.2, 0.3, 0.4 } } } })
	eq(TipTrailDB.settings.preset, "custom", "settings matching none: Custom")
	Boot({ db = { settings = { preset = "sparkly" } } })
	eq(TipTrailDB.settings.preset, "default", "an unknown preset: from the settings")
end)

Scenario("unknown settings are dropped; reset gives fresh copies of the default colors", function()
	local ns = Boot({ db = { settings = { sparkle = true, enabled = true } } })
	eq(TipTrailDB.settings.sparkle, nil, "an unknown setting dropped")
	Slash("reset")
	ns.SetColor("background", 1, 0, 0)
	Slash("reset")
	SameColor(TipTrailDB.settings.background, { 0.02, 0.02, 0.03, 0.92 }, "a second reset: the default again")
	SameColor(ns.DEFAULTS.background, { 0.02, 0.02, 0.03, 0.92 }, "the defaults themselves untouched")
end)

Scenario("saved look settings with broken values are repaired", function()
	Boot({ db = { settings = { background = { 1, "x", 0, 1 }, border = { 0.5, 0.5, 0.5, 9 }, styled = "yes", gatherer = 1, learn = "no" } } })
	local s = TipTrailDB.settings
	SameColor(s.background, { 0.02, 0.02, 0.03, 0.92 }, "a broken color: the default")
	SameColor(s.border, { 0.5, 0.5, 0.5, 1 }, "an opacity too high: clamped")
	eq(s.styled, false, "styled")
	eq(s.gatherer, false, "gatherer")
	eq(s.learn, true, "learn")
	Boot({ db = { settings = { background = { 0 / 0, 0, 0, 1 }, border = "red" } } })
	SameColor(TipTrailDB.settings.background, { 0.02, 0.02, 0.03, 0.92 }, "NaN: the default")
	SameColor(TipTrailDB.settings.border, { 0.4, 0.4, 0.42, 1 }, "not a table: the default")
end)

-- ---------------------------------------------------------------------------
-- Learning from loot
-- ---------------------------------------------------------------------------

Scenario("skinning: noted by kind of creature, with its name, level and type", function()
	local ns = Boot()
	local wolf = Mob(1131, "Young Wolf", 12, 1)
	Skin(wolf, { LEATHER, { 2318, "Light Leather", 2 } })
	local l = TipTrailDB.learned
	local rec = l.mobs[1131]
	ok(rec ~= nil, "noted under the creature's ID")
	eq(rec.n, 1, "one skin")
	eq(rec.items[2318], 1, "Light Leather in one skin (two slots of it count once)")
	eq(rec.qty[2318], 3, "three in all")
	eq(rec.name, "Young Wolf", "its name, from the cast")
	eq(rec.level, 12, "its level, from the target")
	eq(rec.ctype, 1, "its type")
	eq(l.items[2318].name, "Light Leather", "the item's name kept")
	eq(l.items[2318].icon, 3318, "its icon")
	eq(l.version, 1, "layout 1")
	Skin(Mob(1131, "Young Wolf", 12, 1), { HIDE })
	eq(rec.n, 2, "another wolf: the same record")
	eq(rec.items[783], 1, "Light Hide once")
	eq(rec.items[2318], 1, "Light Leather still once")
end)

Scenario("skinning: another rank's spell, known by its name", function()
	local ns = Boot({ before = function() M.spellNames[88888] = "Skinning" end })
	Skin(Mob(500, "Boar"), { LEATHER }, { spell = 88888 })
	eq(TipTrailDB.learned.mobs[500].n, 1, "noted")
end)

Scenario("loot that is not from gathering is not noted", function()
	local ns = Boot()
	local mob = Mob(600, "Kobold", 5, 7)
	M.Loot({ slots = { { id = 2589, name = "Linen Cloth", source = mob.guid } } })
	M.CastSent(133, "Kobold")
	Wait(1)
	M.Loot({ slots = { { id = 2589, name = "Linen Cloth", source = mob.guid } } })
	M.CastSent(8613, "Wolf")
	Wait(16)
	M.Loot({ slots = { { id = 2318, name = "Light Leather", source = mob.guid } } })
	eq(next(TipTrailDB.learned.mobs), nil, "nothing: corpse loot, another spell, a skinning too long ago")
	local cast = M.CastSent(8613, "Wolf")
	M.CastFailed(cast)
	Wait(1)
	M.Loot({ slots = { { id = 2318, name = "Light Leather", source = mob.guid } } })
	cast = M.CastSent(8613, "Wolf")
	M.CastFailed(cast, true)
	Wait(1)
	M.Loot({ slots = { { id = 2318, name = "Light Leather", source = mob.guid } } })
	eq(next(TipTrailDB.learned.mobs), nil, "nothing: a cast that failed or was interrupted")
	M.Loot({ slots = { { money = true } } })
	-- (The corpse's own loot is noted for the kill lines: once, however often it is opened.)
	local drops = TipTrailDB.learned.drops[600]
	ok(drops ~= nil and drops.k == 1 and drops.n == 1, "the corpse counted once, as a kill")
end)

Scenario("each loot window counts once; the next one counts again", function()
	local ns = Boot()
	local mob = Mob(700, "Bear")
	M.units.target = mob
	M.CastSent(8613, "Bear")
	Wait(1)
	M.Loot({ slots = { { id = 2318, name = "Light Leather", source = mob.guid } } }, true)
	M.Fire("LOOT_READY", false)
	M.Fire("LOOT_OPENED", false, false)
	eq(TipTrailDB.learned.mobs[700].n, 1, "LOOT_READY and LOOT_OPENED, and again: once")
	M.CloseLoot()
	Skin(Mob(700, "Bear"), { LEATHER })
	eq(TipTrailDB.learned.mobs[700].n, 2, "the next window counts")
end)

Scenario("learning off: nothing noted, what was learned is kept", function()
	local ns = Boot()
	Skin(Mob(1, "Wolf"), { LEATHER })
	Slash("learn off")
	ok(string.find(LastChat(), "What was learned so far is kept", 1, true) ~= nil, "said")
	Skin(Mob(1, "Wolf"), { LEATHER })
	eq(TipTrailDB.learned.mobs[1].n, 1, "not noted while off")
	Slash("learn on")
	Skin(Mob(1, "Wolf"), { LEATHER })
	eq(TipTrailDB.learned.mobs[1].n, 2, "noted again")
end)

Scenario("mining and herbs: by the vein's or herb's name", function()
	local ns = Boot()
	Gather(2575, "Copper Vein", { { 2770, "Copper Ore", 2 }, { 2835, "Rough Stone", 1 } })
	Gather(2575, "Copper Vein", { { 2770, "Copper Ore", 3 } })
	Gather(2366, "Peacebloom", { { 2447, "Peacebloom" } })
	local nodes = TipTrailDB.learned.nodes
	eq(nodes["Copper Vein"].n, 2, "two veins")
	eq(nodes["Copper Vein"].kind, "mine", "mining")
	eq(nodes["Copper Vein"].items[2770], 2, "ore both times")
	eq(nodes["Copper Vein"].qty[2770], 5, "five ore")
	eq(nodes["Copper Vein"].items[2835], 1, "stone once")
	eq(nodes.Peacebloom.kind, "herb", "an herb")
	M.CastSent(2575, nil)
	Wait(1)
	M.Loot({ slots = { { id = 2770, name = "Copper Ore", source = M.ObjectGUID(1731) } } })
	eq(nodes["Copper Vein"].n, 2, "a cast that named no vein: not noted")
end)

Scenario("fishing: open water by zone; your bobber's name learned", function()
	local ns = Boot()
	Fish(M.ObjectGUID(35591), { { 6291, "Raw Brilliant Smallfish" } })
	Fish(M.ObjectGUID(35591), { { 6303, "Raw Slitherskin Mackerel" } })
	local l = TipTrailDB.learned
	eq(l.water[1429].n, 2, "two catches in the zone")
	eq(next(l.pools), nil, "no pool")
	eq(l.bobber["Fishing Bobber"], 2, "what you pointed at just before the catch: your bobber")
	M.mapID = 1411
	Fish(M.ObjectGUID(35591), { { 6291, "Raw Brilliant Smallfish" } })
	eq(l.water[1411].n, 1, "another zone")
end)

Scenario("fishing: a pool by its object ID, named from what you pointed at while fishing it", function()
	local ns = Boot()
	local pool = M.ObjectGUID(180682)
	Fish(pool, { { 6358, "Oily Blackmouth" } }, { poolName = "Oily Blackmouth School" })
	local rec = TipTrailDB.learned.pools[180682]
	ok(rec ~= nil, "noted under the pool's ID")
	eq(rec.n, 1, "one catch")
	eq(rec.names["Oily Blackmouth School"], 1, "the pool's name has a vote")
	eq(rec.names["Fishing Bobber"], nil, "the bobber's name has none")
	eq(TipTrailDB.learned.bobber["Fishing Bobber"], 1, "it is taken for the bobber")
	eq(ns.Learn.PoolName(rec), "Oily Blackmouth School", "named")
	-- Another pool of the same kind, another ID; you pointed at nothing else.
	Fish(M.ObjectGUID(180750), { { 6358, "Oily Blackmouth" }, { 6359, "Firefin Snapper" } }, { poolName = "Oily Blackmouth School" })
	Slash("gatherer on")
	M.HoverObject("Oily Blackmouth School", nil)
	local d = Doubles()
	eq(d[1] and d[1].left, "Fishing", "the pool's tooltip: Fishing")
	eq(d[1] and d[1].right, "2 catches", "both pools of that name count together")
	ok(d[2] and string.find(d[2].left, "Oily Blackmouth", 1, true) and d[2].right == "100%", "the pool's fish, every time")
	ok(d[3] and string.find(d[3].left, "Firefin Snapper", 1, true) and d[3].right == "50%", "another fish, half the time")
	M.HoverObject("Fishing Bobber", nil)
	eq(#Doubles(), 0, "the bobber shows nothing")
end)

Scenario("fishing: a mailbox pointed at once does not name the pool", function()
	local ns = Boot()
	local pool = M.ObjectGUID(180682)
	M.HoverObject("Mailbox", nil)
	Fish(pool, { { 6358, "Oily Blackmouth" } }, { poolName = "Oily Blackmouth School" })
	Fish(pool, { { 6358, "Oily Blackmouth" } }, { poolName = "Oily Blackmouth School" })
	local rec = TipTrailDB.learned.pools[180682]
	eq(rec.names.Mailbox, 1, "one vote for the mailbox")
	eq(rec.names["Oily Blackmouth School"], 2, "two for the pool")
	eq(ns.Learn.PoolName(rec), "Oily Blackmouth School", "the pool wins")
end)

Scenario("fishing: when the game names a pool's object, that settles its name", function()
	local ns = Boot()
	local pool = M.ObjectGUID(180658)
	Fish(pool, { { 6522, "Deviate Fish" } }, { bobber = false })
	local rec = TipTrailDB.learned.pools[180658]
	eq(ns.Learn.PoolName(rec), nil, "nothing pointed at: no name yet")
	Slash("gatherer on")
	M.HoverObject("School of Deviate Fish", M.ObjectGUID(180658))
	eq(rec.names["School of Deviate Fish"], 5, "the game's own word counts for five")
	ok(Doubles()[1] and Doubles()[1].left == "Fishing", "and the lines show at once")
	M.HoverObject("School of Deviate Fish", M.ObjectGUID(180658))
	eq(rec.names["School of Deviate Fish"], 5, "once is enough")
end)

Scenario("many kinds of item: the rarest go past 24", function()
	local ns = Boot()
	local mob = Mob(42, "Collector")
	for i = 1, 30 do
		local items = { LEATHER }
		items[2] = { 10000 + i, "Oddity " .. i }
		Skin(mob, items)
	end
	local rec = TipTrailDB.learned.mobs[42]
	local kinds = 0
	for _ in pairs(rec.items) do kinds = kinds + 1 end
	eq(kinds, 24, "24 kinds kept")
	eq(rec.items[2318], 30, "the common one kept")
	eq(rec.n, 30, "every skin counted")
end)

Scenario("a hidden loot source: skins not noted, no error", function()
	local ns = Boot()
	local mob = Mob(77, "Raptor")
	M.units.target = mob
	M.CastSent(8613, "Raptor")
	Wait(1)
	M.Loot({ secretSource = true, slots = { { id = 2318, name = "Light Leather", source = mob.guid } } })
	eq(TipTrailDB.learned.mobs[77], nil, "not noted")
end)

-- ---------------------------------------------------------------------------
-- The gatherer lines
-- ---------------------------------------------------------------------------

-- Four wolves skinned: leather each time, hide twice, scraps once.
local function FourWolves()
	Skin(Mob(1131, "Young Wolf", 12, 1), { LEATHER, HIDE })
	Skin(Mob(1131, "Young Wolf", 12, 1), { LEATHER })
	Skin(Mob(1131, "Young Wolf", 12, 1), { LEATHER, HIDE, SCRAPS })
	Skin(Mob(1131, "Young Wolf", 12, 1), { LEATHER })
end

Scenario("gatherer: a skinned creature shows Skinning, its count and the top 3 with how often", function()
	local ns = Boot()
	FourWolves()
	Skin(Mob(1131, "Young Wolf", 12, 1), { LEATHER, { 1000, "Rare Fang", 1, 2 }, { 1001, "Rarer Claw", 1, 3 } })
	Slash("gatherer on")
	M.HoverMob(Mob(1131, "Young Wolf", 12, 1))
	local d = Doubles()
	eq(#d, 4, "a title and three items")
	eq(d[1].left, "Skinning", "title")
	eq(d[1].right, "5 skins", "count")
	ok(string.find(d[2].left, "Light Leather", 1, true) ~= nil, "the most common first")
	eq(d[2].right, "100%", "every time")
	ok(string.find(d[3].left, "Light Hide", 1, true) ~= nil, "then hide")
	eq(d[3].right, "40%", "two of five")
	ok(string.find(d[4].left, "Rare Fang", 1, true) ~= nil, "then, of those once, the lowest item ID")
	eq(d[4].right, "20%", "one of five")
	ok(string.find(d[2].left, "|T3318:14:14|t", 1, true) ~= nil, "with its icon")
	eq(d[4].lcolor[1], 0.12, "in its quality's color")
	eq(GameTooltip.lines[1], "Young Wolf", "after the game's own lines")
	ok(ns.Follow.IsFollowing(GameTooltip), "and it follows as usual")
end)

Scenario("gatherer: off by default; on shows the lines; off again does not", function()
	local ns = Boot()
	FourWolves()
	M.HoverMob(Mob(1131, "Young Wolf", 12, 1))
	eq(#Doubles(), 0, "off by default")
	Slash("gatherer on")
	M.HoverMob(Mob(1131, "Young Wolf", 12, 1))
	ok(#Doubles() > 0, "on")
	Slash("gatherer off")
	M.HoverMob(Mob(1131, "Young Wolf", 12, 1))
	eq(#Doubles(), 0, "off again")
	Gather(2575, "Copper Vein", { { 2770, "Copper Ore" } })
	M.HoverObject("Copper Vein", M.ObjectGUID(1731))
	eq(#Doubles(), 0, "a vein: nothing while off")
	Slash("preset gatherer")
	M.HoverMob(Mob(1131, "Young Wolf", 12, 1))
	ok(#Doubles() > 0, "the Gatherer preset turns them on")
end)

Scenario("gatherer: an unskinned beast shows similar ones, else \"not skinned yet\"; others nothing", function()
	local ns = Boot()
	FourWolves()
	Slash("gatherer on")
	M.HoverMob(Mob(2000, "Plainstrider", 13, 1))
	local d = Doubles()
	eq(d[1] and d[1].left, "Skinning", "a beast near in level")
	eq(d[1] and d[1].right, "4 skins of similar (level 11 to 15)", "from similar creatures")
	M.HoverMob(Mob(2001, "Elder Plainstrider", 20, 1))
	d = Doubles()
	eq(#d, 1, "a beast far in level: one line")
	eq(d[1].right, "not skinned yet", "not skinned yet")
	M.HoverMob(Mob(2002, "Kobold", 12, 7))
	eq(#Doubles(), 0, "a humanoid: nothing")
	M.HoverMob({ guid = "Player-4372-00ABCDEF", name = "Somebody", level = 12, player = true })
	eq(#Doubles(), 0, "a player: nothing")
	M.HoverMob({ guid = M.CreatureGUID(1131), name = "Young Wolf", level = 12, ctype = 1, secretGUID = true })
	eq(#Doubles(), 0, "a hidden GUID (some instances): nothing, no error")
end)

Scenario("gatherer: unit frames too (the target frame)", function()
	local ns = Boot()
	FourWolves()
	Slash("gatherer on")
	M.units.target = Mob(1131, "Young Wolf", 12, 1)
	M.HoverUnitFrame(UIFrame("TargetFrameStandIn"), "target")
	eq(Doubles()[1] and Doubles()[1].right, "4 skins", "shown")
end)

Scenario("gatherer: veins and herbs under their tooltips", function()
	local ns = Boot()
	Gather(2575, "Copper Vein", { { 2770, "Copper Ore", 2 }, { 2835, "Rough Stone" } })
	Gather(2575, "Copper Vein", { { 2770, "Copper Ore", 3 } })
	Gather(2366, "Peacebloom", { { 2447, "Peacebloom" } })
	Slash("gatherer on")
	M.HoverObject("Copper Vein", M.ObjectGUID(1731))
	local d = Doubles()
	eq(d[1].left, "Mining", "Mining")
	eq(d[1].right, "2 times mined", "count")
	eq(d[2].right, "100%", "ore")
	eq(d[3].right, "50%", "stone")
	M.HoverObject("Peacebloom", M.ObjectGUID(1617))
	eq(Doubles()[1].left, "Herbalism", "an herb")
	eq(Doubles()[1].right, "1 time picked", "one")
	M.HoverObject("Tin Vein", M.ObjectGUID(1732))
	eq(#Doubles(), 0, "never gathered: nothing")
end)

Scenario("gatherer: shares under 1% and the order of equal ones", function()
	local ns = Boot()
	for i = 1, 150 do
		Skin(Mob(9, "Bat"), i == 1 and { LEATHER, { 4, "Thing D" }, { 3, "Thing C" } } or { LEATHER })
	end
	Slash("gatherer on")
	M.HoverMob(Mob(9, "Bat"))
	local d = Doubles()
	eq(d[2].right, "100%", "always")
	eq(d[3].right, "<1%", "one in 150")
	ok(string.find(d[3].left, "Thing C", 1, true) ~= nil, "equal: the lower item ID first")
end)

Scenario("gatherer: a client without the tooltip data processor: added after the game, laid out again", function()
	local ns = Boot({ before = M.NoTooltipProcessor })
	eq(ns.Gatherer.HookedBy(), "world cursor", "the world cursor hook instead")
	FourWolves()
	Slash("gatherer on")
	local shows = GameTooltip.showCount or 0
	M.HoverMob(Mob(1131, "Young Wolf", 12, 1))
	eq(Doubles()[1] and Doubles()[1].right, "4 skins", "shown")
	ok(GameTooltip.showCount >= shows + 2, "the tooltip laid out again")
	M.HoverObject("Mailbox", nil)
	eq(#Doubles(), 0, "an object without data: nothing")
end)

Scenario("gatherer: an error in a line is reported once, the tooltip still shows", function()
	local ns = Boot()
	FourWolves()
	Slash("gatherer on")
	allowErrors = true
	rawset(GameTooltip, "AddDoubleLine", function() error("boom") end)
	M.HoverMob(Mob(1131, "Young Wolf", 12, 1))
	M.HoverMob(Mob(1131, "Young Wolf", 12, 1))
	ok(GameTooltip:IsShown(), "still shown")
	eq(#TipTrailDB.errors, 1, "logged once")
	ok(ChatCount("ran into an error (gatherer)") == 1, "said once in chat")
	rawset(GameTooltip, "AddDoubleLine", nil)
end)

-- ---------------------------------------------------------------------------
-- What was learned is kept: updates, reloads, reset, damaged files, newer versions
-- ---------------------------------------------------------------------------

-- A copy of a table, all the way down.
local function Copy(t)
	if type(t) ~= "table" then return t end
	local out = {}
	for k, v in pairs(t) do out[k] = Copy(v) end
	return out
end
local function Same(a, b, path)
	path = path or "learned"
	if type(a) ~= type(b) then return path .. ": " .. tostring(a) .. " / " .. tostring(b) end
	if type(a) ~= "table" then
		if a ~= b then return path .. ": " .. tostring(a) .. " / " .. tostring(b) end
		return nil
	end
	for k, v in pairs(a) do
		local d = Same(v, b[k], path .. "." .. tostring(k))
		if d then return d end
	end
	for k in pairs(b) do
		if a[k] == nil then return path .. "." .. tostring(k) .. ": missing" end
	end
	return nil
end

Scenario("learned data is kept across a reload and an update", function()
	local ns = Boot()
	FourWolves()
	Gather(2575, "Copper Vein", { { 2770, "Copper Ore" } })
	Fish(M.ObjectGUID(180682), { { 6358, "Oily Blackmouth" } }, { poolName = "Oily Blackmouth School" })
	local before = Copy(TipTrailDB.learned)
	-- The next login reads the same saved table (a new version of the addon too).
	ns = Boot({ db = TipTrailDB })
	eq(Same(before, TipTrailDB.learned), nil, "every number as it was")
	Slash("gatherer on")
	M.HoverMob(Mob(1131, "Young Wolf", 12, 1))
	eq(Doubles()[1] and Doubles()[1].right, "4 skins", "and shown")
	FourWolves()
	eq(TipTrailDB.learned.mobs[1131].n, 8, "and added to")
end)

Scenario("/trail reset leaves what was learned alone", function()
	local ns = Boot()
	FourWolves()
	Slash("preset dark")
	local before = Copy(TipTrailDB.learned)
	Slash("reset")
	eq(Same(before, TipTrailDB.learned), nil, "untouched")
	ok(string.find(LastChat(), "What was learned is kept", 1, true) ~= nil, "said")
	eq(TipTrailDB.settings.preset, "default", "settings reset")
end)

Scenario("damaged learned data: only the broken entries go", function()
	local good = { n = 3, items = { [2318] = 3, [783] = 1 }, qty = { [2318] = 4, [783] = 1 }, name = "Wolf", level = 12, ctype = 1 }
	local ns = Boot({ db = { learned = {
		version = 1, since = 1700000000,
		items = { [2318] = { name = "Light Leather", quality = 1, icon = 134400 }, [0] = { name = "zero" }, x = { name = "x" }, [5] = "bad" },
		mobs = {
			[1131] = good,
			[1132] = { n = 2, items = { [2318] = 5, [-1] = 1, [1.5] = 1, [783] = "x" }, qty = {} },
			[1133] = { n = 0 },
			[1134] = "nonsense",
			wolf = { n = 1, items = {} },
			[1135] = { n = 1 / 0, items = {} },
		},
		nodes = { ["Copper Vein"] = { n = 1, items = { [2770] = 1 }, qty = { [2770] = 2 }, kind = "mine" }, [""] = { n = 1 }, [7] = { n = 1 } },
		pools = { [180682] = { n = 2, items = { [6358] = 2 }, names = { ["Oily Blackmouth School"] = 2, [3] = 1, Bad = "x" } } },
		water = "gone",
		bobber = { ["Fishing Bobber"] = 2, Odd = -1, [""] = 3 },
	} } })
	local l = TipTrailDB.learned
	eq(Same(good, l.mobs[1131]), nil, "a sound record kept as it was")
	eq(l.mobs[1132].items[2318], 2, "a count above its record's clamped")
	eq(l.mobs[1132].items[-1], nil, "a bad item ID dropped")
	eq(l.mobs[1132].items[783], nil, "a bad count dropped")
	eq(l.mobs[1132].qty[2318], 2, "its quantity at least its count")
	eq(l.mobs[1133], nil, "no count: dropped")
	eq(l.mobs[1134], nil, "not a record: dropped")
	eq(l.mobs.wolf, nil, "a key that is no ID: dropped")
	eq(l.mobs[1135], nil, "an infinite count: dropped")
	eq(l.items[2318].name, "Light Leather", "an item kept")
	eq(l.items[0], nil, "item 0 dropped")
	eq(l.items.x, nil, "item x dropped")
	eq(l.items[5], nil, "not a table: dropped")
	eq(l.nodes["Copper Vein"].qty[2770], 2, "a node kept")
	eq(l.nodes[""], nil, "an empty name dropped")
	eq(l.nodes[7], nil, "a number for a name dropped")
	eq(l.pools[180682].names["Oily Blackmouth School"], 2, "a pool's name kept")
	eq(l.pools[180682].names[3], nil, "a bad name dropped")
	eq(l.pools[180682].names.Bad, nil, "a bad vote dropped")
	eq(type(l.water), "table", "a broken list made empty, the rest kept")
	eq(l.bobber["Fishing Bobber"], 2, "bobber votes kept")
	eq(l.bobber.Odd, nil, "a bad vote dropped")
	eq(l.bobber[""], nil, "an empty name dropped")
	eq(l.since, 1700000000, "when it started, kept")
	Slash("gatherer on")
	M.HoverMob(Mob(1131, "Wolf", 12, 1))
	eq(Doubles()[1] and Doubles()[1].right, "3 skins", "and it works")
end)

Scenario("a newer TipTrail's learned data is left exactly as it is", function()
	local newer = { version = 7, mobs = { [1131] = { n = 9, items = { [2318] = 9 }, qty = { [2318] = 9 }, future = { "x" } } }, shiny = { 1, 2, 3 } }
	local before = Copy(newer)
	local ns = Boot({ db = { learned = newer } })
	eq(ns.Learn.IsReadOnly(), true, "read only")
	eq(ChatCount("saved by a newer TipTrail"), 1, "said once, after login")
	FourWolves()
	Slash("forget yes")
	ok(string.find(LastChat(), "saved by a newer TipTrail", 1, true) ~= nil, "forget refused, and why")
	local _, buttons = Window(ns)
	ok(not buttons.forget:IsEnabled(), "the window's Forget is off")
	eq(Same(before, TipTrailDB.learned), nil, "not a number changed, nothing added or removed")
	Slash("gatherer on")
	M.HoverMob(Mob(1131, "Young Wolf", 12, 1))
	eq(Doubles()[1] and Doubles()[1].right, "9 skins", "but read and shown")
end)

Scenario("learned data with no layout number is taken as layout 1, and kept", function()
	local ns = Boot({ db = { learned = { mobs = { [1131] = { n = 2, items = { [2318] = 2 }, qty = { [2318] = 2 } } } } } })
	eq(TipTrailDB.learned.version, 1, "layout 1")
	eq(TipTrailDB.learned.mobs[1131].n, 2, "kept")
	eq(ns.Learn.IsReadOnly(), false, "learning")
	Boot({ db = { learned = "garbage" } })
	eq(type(TipTrailDB.learned), "table", "not a table: a new one")
	eq(TipTrailDB.learned.version, 1, "layout 1")
end)

Scenario("keys TipTrail does not know are kept (a later version's)", function()
	Boot({ db = { future = { a = 1 }, settings = { enabled = true }, schema = 1 } })
	eq(TipTrailDB.future and TipTrailDB.future.a, 1, "kept")
end)

Scenario("/trail learned, /trail forget asks first, /trail forget yes clears", function()
	local ns = Boot()
	Slash("learned")
	ok(string.find(LastChat(), "Nothing learned yet", 1, true) ~= nil, "nothing yet")
	FourWolves()
	Fish(M.ObjectGUID(35591), { { 6291, "Raw Brilliant Smallfish" } })
	Slash("learned")
	ok(string.find(LastChat(), "Learned (all characters): 1 kind of creature (4 skins), open water in 1 zone (1 catch).", 1, true) ~= nil, "the summary: " .. LastChat())
	Slash("forget")
	ok(string.find(LastChat(), "/trail forget yes", 1, true) ~= nil, "asks for yes")
	eq(TipTrailDB.learned.mobs[1131].n, 4, "nothing forgotten")
	TipTrailDB.learned.since = 1
	Slash("forget yes")
	eq(TipTrailDB.learned.since, time(), "learning counts from now")
	eq(next(TipTrailDB.learned.mobs), nil, "forgotten")
	eq(next(TipTrailDB.learned.water), nil, "all of it")
	eq(TipTrailDB.learned.version, 1, "the layout number stays")
	FourWolves()
	eq(TipTrailDB.learned.mobs[1131].n, 4, "learning starts again")
end)

-- ---------------------------------------------------------------------------
-- Saying what is going on
-- ---------------------------------------------------------------------------

Scenario("/trail status and /trail debug", function()
	local ns = Boot()
	FourWolves()
	Slash("preset gatherer")
	Slash("status")
	ok(ChatCount("Preset: Gatherer. Own colors: |cff40ff40on|r (background #0d140a at 92%, border #8fbd5c at 100%)") == 1, "status: the look")
	ok(ChatCount("Kill lines: |cff40ff40on|r; gatherer lines: |cff40ff40on|r; learning from your loot: |cff40ff40on|r; numbers from all characters. Learned (all characters): 1 kind of creature (4 skins).") == 1, "status: the gatherer")
	M.HoverObject("Oily Blackmouth School", M.ObjectGUID(180682))
	Slash("debug")
	ok(ChatCount("debug, version " .. TOC_VERSION) == 1, "version")
	ok(ChatCount("Look: preset gatherer, own colors on, 4 of 4 tooltips colored now (4 of 4 found), style hook on") == 1, "the look")
	ok(ChatCount("Gatherer: gatherer lines on, kill lines on") == 1, "the gatherer")
	ok(ChatCount("hooked by processor. Last world object: \"Oily Blackmouth School\" #180682 (with GUID).") == 1, "the last world object")
	ok(ChatCount("Spells: Skinning \"Skinning\", Mining \"Mining\", Herb Gathering \"Herb Gathering\", Fishing \"Fishing\", Pick Pocket \"Pick Pocket\".") == 1, "the spells found")
	ok(ChatCount("Last noted: skin, creature 1131") == 1, "the last loot noted")
	ok(ChatCount("Pointed at lately: Oily Blackmouth School #180682.") == 1, "what was pointed at")
	ok(ChatCount("No errors logged.") == 1, "errors")
	allowErrors = true
	ns.LogError("here", "boom|x")
	Slash("debug")
	ok(ChatCount("here: boom||x") == 1, "last errors listed, escaped")
	ok(ChatCount("ran into an error (here): boom||x") == 1, "the first error is said in chat, once")
	ns.LogError("there", "again")
	eq(ChatCount("ran into an error"), 1, "not again")
end)

Scenario("debug says when a gathering spell is not found", function()
	Boot({ before = function() for id in pairs(M.spellNames) do M.spellNames[id] = nil end end })
	Slash("debug")
	ok(ChatCount("Skinning NOT FOUND") == 1, "named")
end)

Scenario("slash: the look, the gatherer, learning, and refusals that say what to type", function()
	local ns = Boot()
	local s = TipTrailDB.settings
	Slash("look on")
	eq(s.styled, true, "look on")
	Slash("look sometimes")
	ok(string.find(LastChat(), "/trail look on", 1, true) ~= nil, "look refused, says how")
	Slash("bg #102030")
	near(s.background[3], 0x30 / 255, 1e-9, "bg is background")
	Slash("border 405060")
	near(s.border[1], 0x40 / 255, 1e-9, "a color without #")
	Slash("border opacity 50")
	near(s.border[4], 0.5, 1e-9, "border opacity")
	Slash("gatherer yes")
	eq(s.gatherer, true, "gatherer on")
	Slash("gatherer maybe")
	ok(string.find(LastChat(), "/trail gatherer on", 1, true) ~= nil, "gatherer refused")
	Slash("learn maybe")
	ok(string.find(LastChat(), "/trail learn on", 1, true) ~= nil, "learn refused")
	Slash("dance|cffff0000")
	ok(ChatCount("unknown command \"dance||cffff0000\"") == 1, "an unknown command echoed safely")
	Slash("side top%")
	eq(s.side, "BOTTOMRIGHT", "a pattern character does not break it")
end)

Scenario("a new account: the welcome once, nothing else", function()
	Boot({ quick = true })
	Wait(8)
	eq(#M.chat, 1, "one line: " .. table.concat(M.chat, " / "))
	ok(ChatCount("tooltips now follow your cursor") == 1, "the welcome")
	ok(ChatCount("|cffffd100/trail|r") == 1, "names /trail")
	ok(ChatCount("Gatherer preset") == 1, "and the Gatherer preset")
	Boot({ db = TipTrailDB })
	eq(#M.chat, 1, "nothing more on the next login")
end)

Scenario("a client that answers nil to IsForbidden still follows and colors", function()
	local ns = Boot({ before = function() M.forbiddenNil = true end })
	eq(GameTooltip:IsForbidden(), nil, "the stand-in answers nil")
	M.HoverUI(UIFrame())
	ok(ns.Follow.IsFollowing(GameTooltip), "follows")
	Slash("look on")
	SameColor(Center(), TipTrailDB.settings.background, "colored")
end)

Scenario("a stay tooltip keeps its spot through changes to the look, the gatherer and learning", function()
	local ns = Boot()
	ns.SetChoice("mode", "stay")
	M.MoveCursor(960, 540)
	M.HoverUI(UIFrame())
	M.MoveCursor(300, 300)
	Slash("preset dark")
	Slash("background #102030")
	Slash("gatherer on")
	Slash("learn off")
	M.Frame()
	CheckAt("TOPLEFT", 984, 516, "still where it opened")
	ns.SetChoice("side", "TOP")
	M.Frame()
	CheckAt("BOTTOM", 300, 324, "a change to where it sits: from the cursor now")
end)

-- ---------------------------------------------------------------------------
-- Soak
-- ---------------------------------------------------------------------------
-- Random use, checked every frame: a follower is allowed and exactly where the
-- settings put it (stick, stay) or between where it was and its target
-- (glide); the tooltip's colors are yours or the game's as the settings say;
-- an item's special style stays until the tooltip hides, whatever is changed;
-- the gatherer lines show only when on, and every loot from gathering is
-- counted once, matched against a count kept here.

-- ---------------------------------------------------------------------------
-- Kills and drops
-- ---------------------------------------------------------------------------

local ME = "Testchar - Testrealm"
local CLOTH = { id = 2589, name = "Linen Cloth", quality = 1 }
local PELT = { id = 4865, name = "Ruined Pelt", quality = 0 }
local BELT = { id = 2213, name = "Worn Mail Belt", quality = 2 }
local RING = { id = 5001, name = "Sapphire Ring", quality = 3 }

-- A wolf killed, and (unless opts.noLootWindow) its corpse looted with these items.
local function KillAndLoot(mob, items, opts)
	opts = opts or {}
	M.Kill(mob.guid, opts)
	if not opts.noLootWindow and not opts.noLoot then
		M.LootCorpse(mob.guid, items, opts)
	end
end

local function Drops(id, pool)
	return (pool or TipTrailDB.learned).drops[id]
end

Scenario("kills: each kill counted once, from PARTY_KILL, UNIT_LOOT or the loot window", function()
	local ns = Boot()
	local mob = Mob(299, "Young Wolf", 5, 1)
	M.Kill(mob.guid)
	eq(Drops(299).k, 1, "a kill counted")
	eq(Drops(299).n, 0, "not looted yet")
	M.Fire("UNIT_LOOT", mob.guid, true)
	M.Fire("PARTY_KILL", M.playerGUID, mob.guid)
	eq(Drops(299).k, 1, "the same corpse again: once")
	M.LootCorpse(mob.guid, { CLOTH })
	M.LootCorpse(mob.guid, { CLOTH })
	eq(Drops(299).n, 1, "looted once, however often it is opened")
	eq(Drops(299).items[2589], 1, "the cloth once")
	-- The game hides who died: UNIT_LOOT still tells.
	KillAndLoot(Mob(299), { CLOTH }, { secret = true })
	eq(Drops(299).k, 2, "a hidden kill with loot: counted")
	-- Hidden, and nothing to loot: the game says nothing usable.
	M.Kill(Mob(299).guid, { secret = true, noLoot = true })
	eq(Drops(299).k, 2, "a hidden kill with nothing to loot: not counted")
	-- Not hidden, nothing to loot: counted.
	M.Kill(Mob(299).guid, { noLoot = true })
	eq(Drops(299).k, 3, "a kill with nothing to loot: counted")
	eq(Drops(299).n, 2, "and not looted")
	-- Only a loot window (the events missed): counted and looted.
	M.LootCorpse(Mob(299).guid, { PELT })
	eq(Drops(299).k, 4, "a corpse looted counts as a kill")
	eq(Drops(299).n, 3, "and as looted")
	-- A corpse with coins only is looted too.
	KillAndLoot(Mob(299), {})
	eq(Drops(299).n, 4, "coins only: looted")
	ok(Drops(299).n <= Drops(299).k, "never more looted than killed")
	-- Not creatures; not loot for you; a hidden UNIT_LOOT: nothing, no error.
	M.Fire("PARTY_KILL", M.playerGUID, M.playerGUID)
	M.Fire("PARTY_KILL", M.playerGUID, M.ObjectGUID(1000))
	M.Fire("UNIT_LOOT", Mob(300).guid, false)
	M.Fire("UNIT_LOOT", M.Secret(Mob(301).guid), true)
	M.Fire("UNIT_LOOT", Mob(302).guid, M.Secret(true))
	M.Fire("PARTY_KILL", nil, nil)
	eq(Drops(300), nil, "UNIT_LOOT without loot: nothing")
	eq(Drops(301), nil, "a secret GUID: nothing")
	eq(Drops(302), nil, "a secret answer: nothing")
	-- Learning off: nothing.
	Slash("learn off")
	KillAndLoot(Mob(299), { CLOTH })
	eq(Drops(299).k, 5, "learning off: not counted")
	Slash("learn on")
	Slash("debug")
	ok(ChatCount("Kills this session: 5 (noticed by PARTY_KILL 3, UNIT_LOOT 1, a loot window 1; PARTY_KILL hidden 2).") == 1,
		"debug says how kills were noticed")
end)

Scenario("kills: pick pocket, gathering, chests and containers are not a corpse's drops", function()
	local ns = Boot()
	local mob = Mob(476, "Kobold Tunneler", 8, 7)
	M.CastSent(921, "Kobold Tunneler")
	Wait(1)
	M.Loot({ slots = { { id = 5001, name = "Sapphire Ring", quality = 3, source = mob.guid } } })
	eq(Drops(476), nil, "pick pocket: not a kill, not a drop")
	eq(next(TipTrailDB.learned.nodes), nil, "nor anything gathered")
	KillAndLoot(mob, { CLOTH })
	eq(Drops(476).k, 1, "then killed")
	Skin(mob, { LEATHER })
	eq(Drops(476).n, 1, "skinning it adds nothing to its drops")
	eq(TipTrailDB.learned.mobs[476].n, 1, "but counts as a skin")
	M.Loot({ slots = { { id = 2589, name = "Linen Cloth", source = M.ObjectGUID(2843) } } })
	M.Loot({ slots = { { id = 2589, name = "Linen Cloth", source = "Item-4372-0-4000000000000001" } } })
	local n = 0
	for _ in pairs(TipTrailDB.learned.drops) do n = n + 1 end
	eq(n, 1, "a chest or a container: nothing")
	-- A skin while learning is off, then a corpse looted soon after with it on:
	-- the corpse's own loot, not a skin (found by the soak).
	Slash("learn off")
	Skin(Mob(1131, "Young Wolf", 12, 1), { LEATHER })
	Slash("learn on")
	KillAndLoot(Mob(299), { CLOTH })
	eq(TipTrailDB.learned.mobs[299], nil, "not taken for a skin")
	eq(Drops(299).n, 1, "a corpse looted")
end)

Scenario("kills: the tooltip lines: kills, looted, the three most common drops in their quality colors", function()
	local ns = Boot()
	local function Wolf() return Mob(299, "Young Wolf", 5, 1) end
	KillAndLoot(Wolf(), { PELT, CLOTH, RING })
	KillAndLoot(Wolf(), { PELT, CLOTH })
	KillAndLoot(Wolf(), { PELT, BELT })
	KillAndLoot(Wolf(), { PELT })
	M.Kill(Wolf().guid, { noLoot = true })
	M.HoverMob(Wolf())
	local d = Doubles()
	eq(#d, 4, "a title and three items")
	eq(d[1].left, "Kills", "the title")
	eq(d[1].right, "5, 4 looted", "killed 5 times, 4 looted")
	ok(string.find(d[2].left, "Ruined Pelt", 1, true) ~= nil, "the most common first: " .. tostring(d[2].left))
	eq(d[2].right, "100%", "on every corpse looted")
	ok(string.find(d[3].left, "Linen Cloth", 1, true) ~= nil, "then the cloth")
	eq(d[3].right, "50%", "on half")
	ok(string.find(d[4].left, "Worn Mail Belt", 1, true) ~= nil, "a tie: the lower item ID first")
	eq(d[4].right, "25%", "on a quarter")
	ok(string.find(Tooltip(), "Sapphire Ring", 1, true) == nil, "only three")
	local colors = { [2] = { 0.62, 0.62, 0.62 }, [3] = { 1, 1, 1 }, [4] = { 0.12, 1, 0 } }
	for i, c in pairs(colors) do
		for j = 1, 3 do
			near(d[i].lcolor[j], c[j], 1e-6, "line " .. i .. ": the name in its quality color")
			near(d[i].rcolor[j], c[j], 1e-6, "line " .. i .. ": the share in the same color")
		end
	end
	-- Never looted: the count only.
	local bear = Mob(1186, "Elder Black Bear", 14, 1)
	M.Kill(bear.guid, { noLoot = true })
	M.Kill(Mob(1186).guid, { noLoot = true })
	M.HoverMob(bear)
	d = Doubles()
	eq(#d, 1, "killed but never looted: the title only")
	eq(d[1].right, "2, none looted", "says so")
	-- A creature never killed: nothing.
	M.HoverMob(Mob(1200, "Kobold Miner", 6, 7))
	eq(#Doubles(), 0, "never killed: no lines")
	-- Off: nothing; the gatherer lines alone.
	Slash("kills off")
	M.HoverMob(Wolf())
	eq(#Doubles(), 0, "kills off: no lines")
	ok(string.find(LastChat(), "kill lines: |cffff4040off|r", 1, true) ~= nil, "said")
	Slash("kills on")
	Slash("gatherer on")
	Skin(Wolf(), { LEATHER })
	M.HoverMob(Wolf())
	d = Doubles()
	eq(d[1].left, "Kills", "both: the kills first")
	eq(d[5].left, "Skinning", "then what it skins for")
	for j = 1, 3 do
		near(d[6].rcolor[j], d[6].lcolor[j], 1e-6, "the gatherer lines' shares in the item's color too")
	end
	Slash("kills off")
	M.HoverMob(Wolf())
	eq(Doubles()[1].left, "Skinning", "kills off: the gatherer lines alone")
	Slash("kills")
	ok(string.find(LastChat(), "/trail kills on", 1, true) ~= nil, "no word: says how")
	-- Hidden identity: no lines, no error.
	Slash("kills on")
	local hidden = Wolf()
	hidden.secretGUID = true
	M.HoverMob(hidden)
	eq(#Doubles(), 0, "a hidden creature: nothing")
end)

Scenario("kills: saved data repaired, and an older file's learned data kept", function()
	local ns = Boot({ db = { learned = { version = 1, mobs = { [1131] = { n = 2, items = { [2318] = 2 }, qty = { [2318] = 2 } } }, drops = {
		[299] = { k = 5, n = 9, items = { [2589] = 12, [0] = 1, [4865] = "x" }, qty = { [2589] = 1 } },
		[300] = { k = 0, n = 1 },
		[301] = "x",
		["Wolf"] = { k = 2, n = 1 },
		[302] = { k = 3, n = 0 / 0, items = { [2589] = 1 } },
		[303] = { k = 2.7, n = -1, name = 5 },
	} } } })
	local d = TipTrailDB.learned.drops
	eq(d[299].n, 5, "never more looted than killed")
	eq(d[299].items[2589], 5, "an item on at most every corpse looted")
	eq(d[299].qty[2589], 5, "and at least that many")
	eq(d[299].items[0], nil, "item 0 dropped")
	eq(d[299].items[4865], nil, "not a count: dropped")
	eq(d[300], nil, "never killed: dropped")
	eq(d[301], nil, "not a record: dropped")
	eq(d.Wolf, nil, "not an ID: dropped")
	eq(d[302].n, 0, "NaN looted: none")
	eq(next(d[302].items), nil, "and no items then")
	eq(d[303].k, 2, "whole kills")
	eq(d[303].n, 0, "never below none")
	eq(d[303].name, nil, "a name that is not text: dropped")
	eq(TipTrailDB.learned.mobs[1131].n, 2, "the skins kept")
	-- 1.0.0's file: no drops at all.
	ns = Boot({ db = { learned = { version = 1, mobs = { [1131] = { n = 2, items = { [2318] = 2 }, qty = { [2318] = 2 } } } } } })
	eq(type(TipTrailDB.learned.drops), "table", "an older file: an empty list of kills")
	eq(TipTrailDB.learned.mobs[1131].n, 2, "its skins kept")
end)

-- ---------------------------------------------------------------------------
-- Numbers from all characters, or this character; settings for all, or one
-- ---------------------------------------------------------------------------

local function Login(name)
	M.character = { name = name or "Testchar", realm = "Testrealm" }
end

Scenario("characters: every loot noted for all characters and for this one; Numbers from picks which", function()
	Login()
	local ns = Boot({ db = { welcomed = true } })
	local mine = TipTrailDB.characters[ME].learned
	ok(mine ~= nil, "this character's own numbers kept apart")
	KillAndLoot(Mob(299), { CLOTH })
	eq(Drops(299).k, 1, "all characters: 1")
	eq(Drops(299, mine).k, 1, "this character: 1")
	FourWolves()
	eq(mine.mobs[1131].n, 4, "skins in its own too")
	-- Another character kills two.
	Login("Alt")
	ns = Boot({ db = TipTrailDB })
	KillAndLoot(Mob(299), { CLOTH })
	KillAndLoot(Mob(299), {})
	eq(Drops(299).k, 3, "all characters: 3")
	eq(Drops(299, TipTrailDB.characters["Alt - Testrealm"].learned).k, 2, "the other character: 2")
	eq(Drops(299, mine).k, 1, "the first character's own: still 1")
	M.HoverMob(Mob(299))
	eq(Doubles()[1].right, "3, 3 looted", "Numbers from all characters: 3")
	Slash("numbers character")
	eq(ns.settings.lootFrom, "character", "saved")
	ok(string.find(LastChat(), "this character learned", 1, true) ~= nil, "said")
	M.HoverMob(Mob(299))
	eq(Doubles()[1].right, "2, 2 looted", "this character: 2")
	eq(Doubles()[2].right, "50%", "its own shares")
	Slash("learned")
	ok(string.find(LastChat(), "Learned (this character): 1 kind of creature killed (2 kills, 2 looted)", 1, true) ~= nil,
		"the summary says whose: " .. LastChat())
	-- The window: Numbers from, and the counts follow.
	local controls = Window(ns)
	local _, learnedRows = ns.Options.Rows()
	eq(learnedRows.drops.value.text, "1 kind, 2 kills, 2 looted", "the window's count: this character's")
	M.PickMenu(controls.lootFrom, "All characters")
	eq(ns.settings.lootFrom, "all", "the window's choice")
	eq(learnedRows.drops.value.text, "1 kind, 3 kills, 3 looted", "all characters' count at once")
	eq(learnedRows.mobs.value.text, "1 kind, 4 skins", "and the skins")
	Slash("from mine")
	eq(ns.settings.lootFrom, "character", "from works too")
	Slash("numbers maybe")
	ok(string.find(LastChat(), "/trail numbers all", 1, true) ~= nil, "a refusal says what to type")
	eq(ns.settings.lootFrom, "character", "and changes nothing")
	-- Forget this character's: the rest stays.
	Slash("forget")
	ok(string.find(LastChat(), "To forget what this character learned", 1, true) ~= nil, "asks first, saying whose")
	Slash("forget yes")
	eq(next(TipTrailDB.characters["Alt - Testrealm"].learned.drops), nil, "this character's forgotten")
	eq(Drops(299).k, 3, "all characters' kept")
	eq(Drops(299, mine).k, 1, "the other character's kept")
	-- Forget all characters': everything, every character's own too.
	Slash("numbers all")
	Slash("forget yes")
	ok(string.find(LastChat(), "on every character", 1, true) ~= nil, "says so")
	eq(next(TipTrailDB.learned.drops), nil, "all characters' forgotten")
	eq(next(mine.drops), nil, "every character's own too")
	eq(next(mine.mobs), nil, "skins too")
	Login()
end)

Scenario("characters: settings for all characters, or this character's own", function()
	Login()
	local ns = Boot({ db = { welcomed = true } })
	eq(ns.OwnSettings(), false, "shared by default")
	Slash("glide")
	Slash("profile character")
	eq(ns.OwnSettings(), true, "own")
	local entry = TipTrailDB.characters[ME]
	eq(entry.settings.mode, "glide", "started as a copy")
	ok(entry.settings.background ~= TipTrailDB.settings.background, "a copy of the colors, not the same table")
	Slash("stick")
	Slash("background #ff0000")
	Slash("kills off")
	eq(TipTrailDB.settings.mode, "glide", "the shared ones keep theirs")
	eq(TipTrailDB.settings.kills, true, "and their kill lines")
	near(TipTrailDB.settings.background[1], 0.02, 1e-6, "and their colors")
	ns = Boot({ db = TipTrailDB })
	eq(ns.OwnSettings(), true, "own after a reload")
	eq(ns.settings.mode, "stick", "its own")
	Login("Alt")
	ns = Boot({ db = TipTrailDB })
	eq(ns.OwnSettings(), false, "another character: shared")
	eq(ns.settings.mode, "glide", "the shared ones")
	eq(TipTrailDB.characters["Alt - Testrealm"].own, nil, "its entry holds only its numbers")
	Login()
	ns = Boot({ db = TipTrailDB })
	Slash("profile all")
	eq(ns.settings.mode, "glide", "shared again")
	eq(TipTrailDB.characters[ME].settings.mode, "stick", "its own kept")
	ok(string.find(LastChat(), "Its own are kept", 1, true) ~= nil, "says so")
	Slash("profile character")
	eq(ns.settings.mode, "stick", "taken again: the kept ones")
	-- The minimap button follows.
	Slash("minimap off")
	eq(TipTrailMinimapButton:IsShown(), false, "own: hidden")
	Slash("profile all")
	eq(TipTrailMinimapButton:IsShown(), true, "shared: shown")
	ok(ns.button.settings == TipTrailDB.minimap, "the shared place")
	-- Reset: only the ones in use.
	Slash("profile character")
	Slash("reset")
	eq(ns.settings.mode, "stick", "its own back to how they came")
	eq(TipTrailDB.settings.mode, "glide", "the shared ones untouched")
	ok(string.find(LastChat(), "This character's own settings", 1, true) ~= nil, "says whose")
	-- The slash command's words and refusals.
	for _, words in ipairs({ "all characters", "shared", "ALL" }) do
		Slash("profile character")
		Slash("profile " .. words)
		eq(ns.OwnSettings(), false, "\"" .. words .. "\": shared")
	end
	for _, words in ipairs({ "this character", "me", "own" }) do
		Slash("profile all")
		Slash("profile " .. words)
		eq(ns.OwnSettings(), true, "\"" .. words .. "\": own")
	end
	Slash("profile maybe|cffff0000")
	ok(string.find(LastChat(), "/trail profile all", 1, true) ~= nil, "a refusal says what to type")
	ok(string.find(LastChat(), "|cffff0000", 1, true) == nil, "the typed text is not echoed raw")
	local before = ChatCount("Settings: this character's own (" .. ME .. ").")
	Slash("status")
	eq(ChatCount("Settings: this character's own (" .. ME .. ")."), before + 1, "status says whose")
	Slash("debug")
	ok(ChatCount("1 with their own settings") >= 1, "debug counts them")
	Slash("help")
	ok(ChatCount("/trail profile all") >= 1 and ChatCount("/trail numbers all") >= 1 and ChatCount("/trail kills on") >= 1, "help lists them")
end)

Scenario("characters: the name not known yet", function()
	Login()
	M.character.nameUnknown = true
	local ns = Boot({ db = { welcomed = true, settings = { mode = "glide", lootFrom = "character" }, characters = {
		[ME] = { own = true, settings = { mode = "stay", lootFrom = "character" } } } } })
	eq(ns.OwnSettings(), false, "the shared ones until the game says who is playing")
	ok(string.find(ns.Learn.Summary(), "has not said who is playing", 1, true) ~= nil, "nothing to show for this character yet")
	KillAndLoot(Mob(299), { CLOTH })
	eq(Drops(299).k, 1, "noted for all characters meanwhile")
	M.HoverMob(Mob(299))
	eq(#Doubles(), 0, "no numbers of this character's to show")
	Slash("profile character")
	ok(string.find(LastChat(), "has not said this character's name yet", 1, true) ~= nil, "a refusal says why")
	M.character.nameUnknown = nil
	Wait(3)
	eq(ns.OwnSettings(), true, "a moment later: its own")
	eq(ns.settings.mode, "stay", "its own setting")
	ok(TipTrailDB.characters[ME].learned ~= nil, "its own numbers from now on")
	KillAndLoot(Mob(299), { CLOTH })
	M.HoverMob(Mob(299))
	eq(Doubles()[1].right, "1, 1 looted", "this character's: the one since")
	-- Not known at load, known at login: at once.
	Login()
	M.character.nameUnknown = true
	TipTrailDB = { welcomed = true, characters = { [ME] = { own = true, settings = { mode = "stay" } } } }
	ns = M.LoadAddon(ADDON_NAME, ADDON_FILES)
	M.Fire("ADDON_LOADED", ADDON_NAME)
	eq(ns.OwnSettings(), false, "at load: shared")
	M.character.nameUnknown = nil
	M.Fire("PLAYER_LOGIN")
	eq(ns.OwnSettings(), true, "at login: its own, at once")
	-- Secret, empty, no realm: not known, nothing saved under a wrong name.
	for _, how in ipairs({ "nameSecret", "nameEmpty", "noRealm" }) do
		Login()
		M.character[how] = true
		ns = Boot({ db = { welcomed = true } })
		Slash("profile character")
		eq(ns.OwnSettings(), false, how .. ": refused")
		eq(next(TipTrailDB.characters), nil, how .. ": nothing saved")
	end
	Login()
end)

Scenario("characters: saved data repaired", function()
	Login()
	local ns = Boot({ db = { welcomed = true, characters = "x" } })
	eq(type(TipTrailDB.characters), "table", "not a table: made again")
	ns = Boot({ db = { welcomed = true, settings = { mode = "glide" }, characters = {
		[5] = { own = true },
		[""] = { own = true },
		["A - R"] = "x",
		["B - R"] = { own = 1, minimap = { angle = 3 } },
		[ME] = { own = true, future = { 1 } },
		["D - R"] = { own = true, settings = { mode = "odd", distance = 500, background = { 2, 0, 0 } }, minimap = { angle = 0 / 0 } },
		["E - R"] = { learned = { drops = { [299] = { k = 2, n = 1 } } } },
	} } })
	local c = TipTrailDB.characters
	eq(c[5], nil, "a key that is not a name: dropped")
	eq(c[""], nil, "an empty name: dropped")
	eq(c["A - R"], nil, "not a table: dropped")
	eq(c["B - R"], nil, "not own, nothing else: dropped")
	eq(c[ME].future[1], 1, "keys a later version knows: left alone")
	eq(c[ME].settings.mode, "glide", "own but lost: a copy of the shared ones")
	eq(ns.OwnSettings(), true, "and in use")
	local d = c["D - R"]
	eq(d.settings.mode, "stick", "not a choice: the default")
	eq(d.settings.distance, 80, "clamped")
	eq(d.settings.background[4], 0.92, "a broken color: the default")
	eq(d.minimap.angle, 145, "NaN angle: the default")
	eq(c["E - R"].learned.drops[299].k, 2, "another character's numbers kept")
end)

Scenario("characters: Settings for in the window, and its strip", function()
	Login()
	local ns = Boot({ db = { welcomed = true } })
	local controls, buttons = Window(ns)
	eq(controls.profile.text, "All characters", "shows All characters")
	eq(ns.Options.Texts().profile:GetText(), "Settings for", "its name")
	M.PickMenu(controls.profile, "This character")
	eq(ns.OwnSettings(), true, "picking This character gives it its own")
	eq(controls.profile.text, "This character", "and says so")
	M.PickMenu(controls.mode, "Glide")
	eq(TipTrailDB.characters[ME].settings.mode, "glide", "the window changes its own")
	eq(TipTrailDB.settings.mode, "stick", "not the shared ones")
	M.PickMenu(controls.profile, "All characters")
	eq(controls.mode.text, "Stick", "back to the shared ones: the window follows at once")
	eq(controls.profile.text, "All characters", "and says so")
	buttons.profileHover:GetScript("OnEnter")(buttons.profileHover)
	ok(string.find(Tooltip(), ME, 1, true) ~= nil, "the tooltip names the character")
	buttons.profileHover:GetScript("OnLeave")(buttons.profileHover)
	controls.enabled:GetScript("OnEnter")(controls.enabled)
	ok(string.find(Tooltip(), "Right-click the minimap button does the same", 1, true) ~= nil, "the switch's tooltip has the hint")
	controls.enabled:GetScript("OnLeave")(controls.enabled)
	-- The try box shows sample kill lines in their colors.
	buttons.try:GetScript("OnEnter")(buttons.try)
	local d = Doubles()
	eq(d[1] and d[1].left, "Kills", "a sample of the kill lines")
	ok(d[4] and string.find(d[4].left, "Worn Mail Belt", 1, true) ~= nil, "with an uncommon item")
	near(d[4].rcolor[1], 0.12, 1e-6, "in green")
	buttons.try:GetScript("OnLeave")(buttons.try)
	-- An older client.
	ns = Boot({ db = { welcomed = true }, before = M.UseLegacyClient })
	controls = Window(ns)
	eq(controls.profile:GetText(), "All characters", "older client: a button")
	controls.profile:Click()
	eq(ns.OwnSettings(), true, "a click: its own")
	eq(controls.profile:GetText(), "This character", "says so")
	controls.profile:Click()
	eq(ns.OwnSettings(), false, "another click: shared")
	controls.profile:Click()
	controls.lootFrom:Click()
	eq(ns.settings.lootFrom, "character", "Numbers from steps through too")
end)

Scenario("soak: random use, checked every frame", function()
	local ns = Boot()
	local seed = SOAK_SEED
	local function rand(n)
		seed = (seed * 1103515245 + 12345) % 2147483648
		return (math.floor(seed / 65536) % n) + 1 -- the high bits: the low ones of this generator repeat
	end
	local frames = { UIFrame("A"), UIFrame("B"), UIFrame("C") }
	local s = ns.settings -- the settings in use (shared, or this character's own: switched every 97 steps)
	local killed, looted = 0, 0 -- wolves killed and looted while learning was on
	local fixed -- where "stay" should hold, in pixels
	local lastOwner
	local skins = 0 -- wolves skinned while learning was on
	local seen = { follow = 0, styled = 0, plain = 0, lines = 0, special = 0 }
	local special = false -- the game's special style is on the tooltip now
	local stale = false -- gatherer lines added before they were turned off, still on the tooltip shown
	local function Allowed()
		return s.enabled and (s.inCombat or not M.combat) and not M.editMode
	end
	local presets = { "default", "gatherer", "dark", "glass" }
	for step = 1, SOAK_STEPS do
		if step % 97 == 0 then
			-- Settings for all characters or this character's own, outside the random walk.
			ns.SetOwnSettings(not ns.OwnSettings())
			s = ns.settings
			fixed = { M.cursorX, M.cursorY }
			stale = stale or #Doubles() > 0
		end
		local r = rand(116)
		if r <= 30 then
			M.MoveCursor(rand(1920) - 1, rand(1080) - 1)
		elseif r <= 38 then
			local owner = frames[rand(3)]
			local wasFollowing = ns.Follow.IsFollowing(GameTooltip)
			M.HoverUI(owner)
			if ns.Follow.IsFollowing(GameTooltip) and not (wasFollowing and lastOwner == owner) then
				fixed = { M.cursorX, M.cursorY }
			end
			lastOwner = owner
		elseif r <= 46 then
			stale = false -- the tooltip is made again
			if rand(2) == 1 then
				M.HoverMob(Mob(1131, "Young Wolf", 12, 1))
			else
				M.HoverWorld("thing " .. step)
			end
			if ns.Follow.IsFollowing(GameTooltip) then fixed = { M.cursorX, M.cursorY } end
			lastOwner = UIParent
		elseif r <= 51 then
			GameTooltip:Hide()
			special = false
			stale = false
		elseif r <= 54 then
			GameTooltip:SetOwner(frames[rand(3)], "ANCHOR_RIGHT")
			GameTooltip:Show()
		elseif r <= 55 then
			M.ShowSpecialItem(frames[rand(3)])
			special = true
		elseif r <= 58 then
			ns.SetChoice("mode", ns.CHOICES.mode.words[rand(3)])
			fixed = { M.cursorX, M.cursorY }
		elseif r <= 61 then
			ns.SetChoice("side", ns.CHOICES.side.words[rand(8)])
			fixed = { M.cursorX, M.cursorY }
		elseif r <= 63 then
			ns.SetFlag("flip", rand(2) == 1)
			fixed = { M.cursorX, M.cursorY }
		elseif r <= 65 then
			ns.SetNumber("distance", rand(81) - 1)
			fixed = { M.cursorX, M.cursorY }
		elseif r <= 67 then
			ns.SetChoice("scope", ns.CHOICES.scope.words[rand(2)])
			fixed = { M.cursorX, M.cursorY }
		elseif r <= 68 then
			M.combat = not M.combat
		elseif r <= 69 then
			ns.SetFlag("inCombat", rand(2) == 1)
			fixed = { M.cursorX, M.cursorY }
		elseif r <= 70 then
			ns.SetFlag("enabled", rand(4) > 1)
			fixed = { M.cursorX, M.cursorY }
		elseif r <= 71 then
			M.editMode = rand(5) == 1
		elseif r <= 73 then
			M.tipW, M.tipH = rand(400) + 50, rand(200) + 20
		elseif r <= 77 then
			ns.SetPreset(presets[rand(4)])
			stale = stale or #Doubles() > 0
		elseif r <= 79 then
			ns.SetFlag("styled", rand(2) == 1)
		elseif r <= 81 then
			ns.SetColor(rand(2) == 1 and "background" or "border", rand(256) / 256, rand(256) / 256, rand(256) / 256)
		elseif r <= 83 then
			ns.SetOpacity(rand(2) == 1 and "background" or "border", (rand(101) - 1) / 100)
		elseif r <= 85 then
			ns.SetFlag("gatherer", rand(2) == 1)
			stale = stale or #Doubles() > 0
		elseif r <= 86 then
			ns.SetFlag("learn", rand(4) > 1)
		elseif r <= 90 then
			local wasOn = s.learn
			Skin(Mob(1131, "Young Wolf", 12, 1), rand(2) == 1 and { LEATHER } or { LEATHER, HIDE }, { wait = 0.5 })
			if wasOn then skins = skins + 1 end
		elseif r <= 113 then
			-- A wolf killed: the game may hide who died, the corpse may hold nothing, it may not be looted.
			local mob = Mob(1131, "Young Wolf", 12, 1)
			local secret, noLoot, on = rand(4) == 1, rand(3) == 1, s.learn
			M.Kill(mob.guid, { secret = secret, noLoot = noLoot })
			local counted = on and (not secret or not noLoot)
			if not noLoot and rand(4) > 1 then
				M.LootCorpse(mob.guid, rand(2) == 1 and { { id = 2589, name = "Linen Cloth", quality = 1 } } or {})
				if on then looted = looted + 1 end
			end
			if counted then killed = killed + 1 end
		else
			ns.SetFlag("kills", rand(2) == 1)
			stale = stale or #Doubles() > 0
		end
		local before = { At() }
		M.Frame(rand(40) / 1000)
		if #M.errors > 0 then
			fail("step " .. step .. ": " .. M.errors[1])
			break
		end
		-- Following
		if ns.Follow.IsFollowing(GameTooltip) then
			if not Allowed() then
				fail("step " .. step .. ": following while not allowed")
				break
			end
			local p, rel, rp, x, y = At()
			if rel ~= UIParent or rp ~= "BOTTOMLEFT" then
				fail("step " .. step .. ": following but not anchored to the screen")
				break
			end
			local cx, cy = M.cursorX, M.cursorY
			if s.mode == "stay" then cx, cy = fixed[1], fixed[2] end
			local ep, ex, ey = Expected(s, cx, cy)
			if s.mode == "glide" then
				if p ~= ep then
					fail("step " .. step .. ": glide on the wrong side " .. tostring(p) .. " / " .. ep)
					break
				end
				if before[1] == ep and before[2] == UIParent then
					local function between(v, a, b) return v >= math.min(a, b) - 1e-6 and v <= math.max(a, b) + 1e-6 end
					if not between(x, before[4], ex) or not between(y, before[5], ey) then
						fail("step " .. step .. ": glide went past its target")
						break
					end
				end
			elseif p ~= ep or math.abs(x - ex) > 1e-6 or math.abs(y - ey) > 1e-6 then
				fail(string.format("step %d: %s at %s %.2f %.2f, expected %s %.2f %.2f", step, s.mode, tostring(p), x, y, ep, ex, ey))
				break
			end
			seen.follow = seen.follow + 1
			count = count + 1
		elseif ns.Follow.Count() == 0 and not DriverIdle() then
			fail("step " .. step .. ": nothing follows but the frame still runs")
			break
		end
		-- The look
		local want = (special and M.SPECIAL_CENTER) or (s.styled and s.background) or M.GAME_CENTER
		local c = Center()
		for i = 1, 3 do
			if math.abs(c[i] - want[i]) > 1e-6 then
				fail(string.format("step %d: background %.3f %.3f %.3f, expected %.3f %.3f %.3f (styled %s, special %s)",
					step, c[1], c[2], c[3], want[1], want[2], want[3], tostring(s.styled), tostring(special)))
				return
			end
		end
		if special then seen.special = seen.special + 1 elseif s.styled then seen.styled = seen.styled + 1 else seen.plain = seen.plain + 1 end
		count = count + 1
		-- The lines: only while on (on a tooltip that shows)
		local lines = GameTooltip:IsShown() and #Doubles() or 0
		if lines > 0 then
			seen.lines = seen.lines + 1
			if not s.gatherer and not s.kills and not stale then
				fail("step " .. step .. ": lines while they are off")
				break
			end
			local first = Doubles()[1].left
			if not stale and ((first == "Kills" and not s.kills) or (first == "Skinning" and not s.gatherer)) then
				fail("step " .. step .. ": " .. first .. " lines while they are off")
				break
			end
		end
		-- The preset always says what the settings are
		if s.preset ~= ns.Look.MatchPreset(s) then
			fail("step " .. step .. ": preset " .. s.preset .. " but the settings are " .. ns.Look.MatchPreset(s))
			break
		end
	end
	local rec = TipTrailDB.learned.mobs[1131]
	eq(rec and rec.n or 0, skins, "every skin while learning was on counted once")
	for whose, pool in pairs({ all = TipTrailDB.learned, character = TipTrailDB.characters[ME].learned }) do
		local drops = pool.drops[1131]
		eq(drops and drops.k or 0, killed, whose .. ": every kill counted once, but those the game hid with nothing to loot")
		eq(drops and drops.n or 0, looted, whose .. ": every corpse looted counted once")
	end
	SOAK_SEEN = seen
	for key, n in pairs(seen) do
		ok(n >= SOAK_STEPS / 200, "the soak visits " .. key .. " often enough (" .. n .. ")")
	end
	count = count + 1
end)

Scenario("fishing: the game says it is fishing loot, whatever was cast; and only then", function()
	local ns = Boot()
	M.Loot({ fishing = true, slots = { { id = 6291, name = "Raw Brilliant Smallfish", source = M.ObjectGUID(35591) } } })
	eq(TipTrailDB.learned.water[1429] and TipTrailDB.learned.water[1429].n, 1, "no cast seen (a reload while fishing): still a catch")
	M.CastSent(7620, nil)
	Wait(5)
	local mob = Mob(600, "Kobold", 5, 7)
	M.Loot({ slots = { { id = 2589, name = "Linen Cloth", source = mob.guid } } })
	eq(TipTrailDB.learned.water[1429].n, 1, "fishing cast, then a corpse looted: not a catch")
	eq(next(TipTrailDB.learned.mobs), nil, "nor a skin")
end)

Scenario("skinning followed by loot from an object is not a creature's", function()
	local ns = Boot()
	M.CastSent(8613, "Wolf")
	Wait(1)
	M.Loot({ slots = { { id = 2318, name = "Light Leather", source = M.ObjectGUID(2843) } } })
	eq(next(TipTrailDB.learned.mobs), nil, "not noted")
end)

Scenario("fishing: the bobber pointed at more than once is never a pool's name", function()
	local ns = Boot()
	local pool = M.ObjectGUID(180682)
	M.HoverObject("Oily Blackmouth School", nil)
	M.CastSent(7620, nil)
	Wait(3)
	M.HoverObject("Fishing Bobber", nil)
	Wait(3)
	M.HoverObject("Oily Blackmouth School", nil)
	Wait(3)
	M.HoverObject("Fishing Bobber", nil)
	Wait(0.5)
	M.Loot({ fishing = true, slots = { { id = 6358, name = "Oily Blackmouth", source = pool } } })
	local rec = TipTrailDB.learned.pools[180682]
	eq(rec.names["Fishing Bobber"], nil, "no vote for the bobber")
	eq(rec.names["Oily Blackmouth School"], 1, "one for the pool, though pointed at twice")
end)

Scenario("fishing: a name voted your bobber more often is not taken for a pool's", function()
	local ns = Boot({ db = { learned = { version = 1,
		pools = { [180682] = { n = 3, items = { [6358] = 3 }, qty = { [6358] = 3 }, names = { ["Fishing Bobber"] = 3, ["Oily Blackmouth School"] = 2 } } },
		bobber = { ["Fishing Bobber"] = 5 } } } })
	eq(ns.Learn.PoolName(TipTrailDB.learned.pools[180682]), "Oily Blackmouth School", "the pool's own name")
	Slash("gatherer on")
	M.HoverObject("Fishing Bobber", nil)
	eq(#Doubles(), 0, "the bobber shows nothing")
end)

Scenario("an object whose GUID is no object's: its number is not taken as a pool's", function()
	local ns = Boot()
	Fish(M.ObjectGUID(180682), { { 6358, "Oily Blackmouth" } }, { bobber = false })
	Slash("gatherer on")
	M.HoverObject("Something", M.CreatureGUID(180682))
	eq(#Doubles(), 0, "nothing shown")
	eq(next(TipTrailDB.learned.pools[180682].names), nil, "and no name settled")
end)
