# Changelog

## 1.1.0 (2026-12-08)

- New: **kills and drops**. Under a creature you or your group killed: how many times, how many of those corpses you looted, and the three items they held most often, each with how often. Each item's name and share are in the item's quality color. On by default; `/trail kills off` (or Show kills and drops on the Loot tab) turns them off. Learned from your own kills and loot: Pick Pocket, chests and containers are left out.
- New: **Numbers from** all characters or this character. Everything learned is now noted for all your characters together and for each one apart, and the lines show the one you pick (`/trail numbers all`, `/trail numbers character`). What was learned before this version counts for all characters. Forget clears what is shown: with all characters, everything; with this character, its own.
- New: **Settings for** all characters or this character only, at the top of the settings window (`/trail profile all`, `/trail profile character`). This character gives the character you are playing its own settings, starting as a copy of the shared ones. Reset puts back only the settings in use.
- The gatherer lines' shares are now in the item's quality color too.
- The Gatherer tab is now the Loot tab. The settings window is a little taller (500 instead of 470). The hint beside the switch moved into the switch's tooltip, to make room for Settings for.
- Fixed: a gathering cast whose loot came while learning was off could make the next corpse you looted count as that gathering.

## 1.0.0 (2026-12-08)

First release.

- Tooltips follow the mouse cursor instead of sitting in the game's corner: **Stick** (moves with the cursor), **Glide** (trails a little behind, smoothly) or **Stay** (opens beside the cursor and holds still).
- Eight sides round the cursor, a distance from 0 to 80, and flipping to the other side near the screen's edges.
- Every corner tooltip, or only things in the world; in combat too, or not.
- Your own background and border colors, each with its opacity, or the game's own look. Item comparisons and item links get the same colors; items with a special style keep theirs.
- Presets: **Default**, **Gatherer**, **Dark** and **Glass**. A change afterwards makes it **Custom**.
- The Gatherer lines: what a creature skins for, and what a fishing pool, vein or herb gives, with how often, the three most common items. Learned from your own skinning, fishing, mining and herb gathering, on all your characters; kept through every update and by `/trail reset`; cleared only by Forget.
- A settings window in the game's own style, with three tabs (Following, Look, Gatherer) and a box to point at to try your settings.
- `/trail` commands for everything the window does, plus `status`, `learned`, `forget` and `debug`.
- Leatrix Plus moving world tooltips too is noticed, and TipTrail says once how to hand them over.
