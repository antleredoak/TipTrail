-- SPDX-License-Identifier: MIT
-- TipTrail
-- Following: takes over the tooltips the game puts in its corner and keeps
-- them beside the cursor.
--
-- The game puts a tooltip in its corner with GameTooltip_SetDefaultAnchor
-- (unit frames, the minimap, bars, and the world through
-- GameTooltip:SetWorldCursor). Both are hooked with hooksecurefunc, which
-- runs after the game's own code and leaves it untouched. A hooked tooltip is
-- then moved with ClearAllPoints and SetPoint only: TipTrail never sets its
-- owner, shows it, hides it or writes into it, so the game's own handling of
-- the tooltip (and of secret values in combat) stays as it was.
--
-- A tooltip follows until it hides or anything else places it: the game or
-- another addon giving it a new owner or anchor. Then it is left alone.

local _, ns = ...

local Follow = {}
ns.Follow = Follow

local GLIDE_RATE = 14 -- how fast "glide" catches up: the gap shrinks by e^-14 per second
local SNAP = 0.25 -- a gliding tooltip this close to its place is put on it
local DRIFT = 1 -- a tooltip whose anchor moved further than this from where it was put is no longer ours

-- Each side, as a horizontal and a vertical step from the cursor (1 right or up, -1 left or down).
local DIRECTION = {
	TOPLEFT = { -1, 1 }, TOP = { 0, 1 }, TOPRIGHT = { 1, 1 },
	LEFT = { -1, 0 }, RIGHT = { 1, 0 },
	BOTTOMLEFT = { -1, -1 }, BOTTOM = { 0, -1 }, BOTTOMRIGHT = { 1, -1 },
}
Follow.DIRECTION = DIRECTION

-- The point of the tooltip that goes next to the cursor: the corner or edge facing it.
local function FacingPoint(h, v)
	local point = ((v > 0 and "BOTTOM") or (v < 0 and "TOP") or "") .. ((h > 0 and "LEFT") or (h < 0 and "RIGHT") or "")
	return point ~= "" and point or "CENTER"
end
Follow.FacingPoint = FacingPoint

-- Numbers and yes / no answers from the game go through ns.Plain and ns.Known
-- (Core.lua): nil when the game hides them as secret values, which an addon may
-- not compare or do sums on (the size of a tooltip showing secret text in
-- combat, say). Callers treat nil as the answer that leaves the tooltip alone.
local Plain, Known = ns.Plain, ns.Known

-- Whether the tooltip's position is secret: a hidden answer counts as yes; no
-- answer at all (an older client) as no.
local function AnchoringSecret(tooltip)
	if type(tooltip.IsAnchoringSecret) ~= "function" then
		return false
	end
	local answer = tooltip:IsAnchoringSecret()
	return ns.IsSecret(answer) or answer == true
end

local states = {} -- [tooltip] = what it is following, while it follows
local driver = CreateFrame("Frame")
local worldHooked = false
local initialized = false
local Report = ns.ReportOnce -- errors in here must not repeat every frame

-- Whether tooltips may follow at the moment.
local function Allowed()
	local settings = ns.settings
	if not settings or not settings.enabled then
		return false
	end
	if not settings.inCombat and InCombatLockdown() then
		return false
	end
	-- In Edit Mode the game hides the corner tooltip so it does not cover the
	-- tooltip's own frame there; leave that to it.
	local editMode = _G.EditModeManagerFrame
	if editMode and editMode.IsEditModeActive and editMode:IsEditModeActive() then
		return false
	end
	return true
end

-- A tooltip this addon may touch. GameTooltip_SetDefaultAnchor is also handed
-- frames that are not tooltips at all (the gamepad radial passes the queue
-- status frame), and forbidden frames may not be touched. "Yes", or an answer
-- the game hides, keeps it out; no answer at all (nil, as some clients give for
-- "no") does not, or every tooltip would silently stay in its corner. Moving a
-- forbidden one would only fail, and that is caught.
local function Forbidden(tooltip)
	local answer = ns.Call(tooltip.IsForbidden, tooltip)
	return ns.IsSecret(answer) or answer == true
end
Follow.Forbidden = Forbidden

local function IsTooltip(tooltip)
	if type(tooltip) ~= "table" or type(tooltip.IsForbidden) ~= "function" then
		return false
	end
	if Forbidden(tooltip) then
		return false
	end
	return type(tooltip.IsObjectType) == "function" and Known(tooltip:IsObjectType("GameTooltip")) == true
end

-- Still where GameTooltip_SetDefaultAnchor put it (on the game's corner), not
-- already taken somewhere else by another addon's hook.
local function IsInCorner(tooltip)
	if AnchoringSecret(tooltip) then
		return false
	end
	if tooltip:GetAnchorType() ~= "ANCHOR_NONE" then
		return false
	end
	local corner, shared = _G.GameTooltipDefaultContainer, _G.SharedTooltipDefaultContainer
	for i = 1, tooltip:GetNumPoints() do
		local _, relativeTo = tooltip:GetPoint(i)
		if relativeTo ~= nil and (relativeTo == corner or relativeTo == shared) then
			return true
		end
	end
	return false
end

-- Still placed where this addon put it, by nobody else since.
local function StillOurs(state)
	local tooltip = state.tooltip
	if Forbidden(tooltip) or Known(tooltip:IsShown()) ~= true then
		return false
	end
	if tooltip:GetOwner() ~= state.owner or tooltip:GetAnchorType() ~= "ANCHOR_NONE" then
		return false
	end
	if AnchoringSecret(tooltip) then
		return false
	end
	if tooltip:GetNumPoints() ~= 1 then
		return false
	end
	local point, relativeTo, relativePoint, x, y = tooltip:GetPoint(1)
	x, y = Plain(x), Plain(y)
	return point == state.point and relativeTo == UIParent and relativePoint == "BOTTOMLEFT"
		and x ~= nil and y ~= nil and math.abs(x - state.x) <= DRIFT and math.abs(y - state.y) <= DRIFT
end

-- Works out where the tooltip goes now and puts it there. Returns false when
-- that cannot be worked out (the tooltip's scale or the cursor is secret).
--   elapsed  seconds since the last frame (for "glide"); 0 at the start
--   force    set the anchor even if it has not changed (the game has just moved it)
local function Place(state, elapsed, force)
	local tooltip = state.tooltip
	local settings = ns.settings
	local scale = Plain(tooltip:GetEffectiveScale())
	if not scale or scale <= 0 then
		return false
	end
	local cursorX, cursorY
	if settings.mode == "stay" then
		cursorX, cursorY = state.fixedX, state.fixedY
	else
		cursorX, cursorY = GetCursorPosition()
	end
	cursorX, cursorY = Plain(cursorX), Plain(cursorY)
	if not cursorX or not cursorY then
		return false
	end
	-- Into the tooltip's own units, counted from the bottom left of the screen.
	local x, y = cursorX / scale, cursorY / scale
	local distance = settings.distance
	local direction = DIRECTION[settings.side] or DIRECTION.BOTTOMRIGHT
	local h, v = direction[1], direction[2]

	-- Near an edge, go to the other side of the cursor if the tooltip fits there.
	-- Needs the tooltip's size; when that is secret, the game's own clamping keeps
	-- it on the screen instead.
	if settings.flip then
		local width, height = Plain(tooltip:GetWidth()), Plain(tooltip:GetHeight())
		local uiScale = Plain(UIParent:GetEffectiveScale())
		local screenWidth, screenHeight = Plain(UIParent:GetWidth()), Plain(UIParent:GetHeight())
		if width and height and uiScale and screenWidth and screenHeight then
			screenWidth = screenWidth * uiScale / scale
			screenHeight = screenHeight * uiScale / scale
			if h > 0 and x + distance + width > screenWidth and x - distance - width >= 0 then
				h = -1
			elseif h < 0 and x - distance - width < 0 and x + distance + width <= screenWidth then
				h = 1
			end
			if v < 0 and y - distance - height < 0 and y + distance + height <= screenHeight then
				v = 1
			elseif v > 0 and y + distance + height > screenHeight and y - distance - height >= 0 then
				v = -1
			end
		end
	end

	local point = FacingPoint(h, v)
	local targetX, targetY = x + h * distance, y + v * distance
	local newX, newY = targetX, targetY
	if settings.mode == "glide" and state.point == point and state.x then
		local step = 1 - math.exp(-GLIDE_RATE * (elapsed or 0))
		newX = state.x + (targetX - state.x) * step
		newY = state.y + (targetY - state.y) * step
		if math.abs(targetX - newX) < SNAP and math.abs(targetY - newY) < SNAP then
			newX, newY = targetX, targetY
		end
	end

	if force or point ~= state.point or newX ~= state.x or newY ~= state.y then
		tooltip:ClearAllPoints()
		tooltip:SetPoint(point, UIParent, "BOTTOMLEFT", newX, newY)
		state.point, state.x, state.y = point, newX, newY
	end
	return true
end

local function Step(state, elapsed)
	if not Allowed() or not StillOurs(state) or not Place(state, elapsed, false) then
		states[state.tooltip] = nil
	end
end

local function OnUpdate(_, elapsed)
	for tooltip, state in pairs(states) do
		local ok, err = pcall(Step, state, elapsed)
		if not ok then
			states[tooltip] = nil
			Report("follow", err)
		end
	end
	if next(states) == nil then
		driver:SetScript("OnUpdate", nil)
	end
end

-- Starts a tooltip following the cursor, if it may. Returns true if it does.
--   owner  the frame the game gave the tooltip to (its owner)
--   world  the tooltip is for something in the world
local function Begin(tooltip, owner, world)
	if not Allowed() or not IsTooltip(tooltip) then
		return false
	end
	if tooltip:GetOwner() ~= owner or not IsInCorner(tooltip) then
		return false
	end
	local previous = states[tooltip]
	local state
	if previous and previous.owner == owner and owner ~= UIParent then
		-- The same frame put its tooltip in the corner again (many do that every
		-- few tenths of a second to refresh it): carry on from where it was.
		state = previous
	else
		state = { tooltip = tooltip, owner = owner }
		state.fixedX, state.fixedY = GetCursorPosition()
		if previous and ns.settings.mode == "glide" then
			-- From one thing straight to the next: glide on from where the last one was.
			state.point, state.x, state.y = previous.point, previous.x, previous.y
		end
		states[tooltip] = state
	end
	state.world = world and true or false
	if not Place(state, 0, true) then
		states[tooltip] = nil -- left in the corner
		return false
	end
	driver:SetScript("OnUpdate", OnUpdate)
	return true
end

-- GameTooltip_SetDefaultAnchor(tooltip, parent) has just put a tooltip in the corner.
local function OnDefaultAnchor(tooltip, parent)
	local settings = ns.settings
	if not settings then
		return
	end
	if settings.scope == "all" then
		Begin(tooltip, parent, false)
	elseif not worldHooked and parent == UIParent then
		-- Only things in the world, on a client without SetWorldCursor: the world's
		-- tooltips are the ones given to the whole screen.
		Begin(tooltip, parent, true)
	end
end

-- The value of Enum.WorldCursorAnchorType.Default: "put it where tooltips go".
local function WorldDefault()
	local enum = Enum and Enum.WorldCursorAnchorType
	return (enum and enum.Default) or 1
end

-- GameTooltip:SetWorldCursor(anchorType, parent) has just shown (or cleared) the
-- tooltip of something in the world.
local function OnWorldCursor(tooltip, anchorType, parent)
	local settings = ns.settings
	if settings and settings.scope == "world" and anchorType == WorldDefault() then
		Begin(tooltip, parent or UIParent, true)
	end
end

function Follow.Init()
	if initialized then
		return
	end
	initialized = true
	hooksecurefunc("GameTooltip_SetDefaultAnchor", function(tooltip, parent)
		local ok, err = pcall(OnDefaultAnchor, tooltip, parent)
		if not ok then
			Report("anchor", err)
		end
	end)
	if GameTooltip and type(GameTooltip.SetWorldCursor) == "function" then
		hooksecurefunc(GameTooltip, "SetWorldCursor", function(tooltip, anchorType, parent)
			local ok, err = pcall(OnWorldCursor, tooltip, anchorType, parent)
			if not ok then
				Report("world", err)
			end
		end)
		worldHooked = true
	end
end

-- After a setting changes. Anything that may no longer follow stops (and is
-- left where it is); the rest picks the change up on the next frame. "Stay"
-- holds from where the cursor is now.
function Follow.Refresh()
	if not Allowed() then
		Follow.StopAll()
		return
	end
	local cursorX, cursorY = GetCursorPosition()
	for tooltip, state in pairs(states) do
		if ns.settings.scope == "world" and not state.world then
			states[tooltip] = nil
		else
			state.fixedX, state.fixedY = cursorX, cursorY
		end
	end
end

function Follow.StopAll()
	for tooltip in pairs(states) do
		states[tooltip] = nil
	end
	driver:SetScript("OnUpdate", nil)
end

-- How many tooltips are following now, and whether the world's hook is in place.
function Follow.Count()
	local count = 0
	for _ in pairs(states) do
		count = count + 1
	end
	return count
end

function Follow.IsFollowing(tooltip)
	return states[tooltip] ~= nil
end

function Follow.HasWorldHook()
	return worldHooked
end
