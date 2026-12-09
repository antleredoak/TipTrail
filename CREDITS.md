# Credits

## Original work

All of TipTrail's code, its tests and its icon are original, by AntleredOak, under the MIT license (see [LICENSE](LICENSE)). The icon (`Media/TipTrail.tga`, and `docs/logo.png` at 512 px: a gilded pointer, a trail of glowing motes and a tooltip card, painted in the style of the game's own icons) is drawn from scratch by `tests/make_textures.py`; it uses no game art.

TipTrail uses no libraries. The minimap button (`MinimapButton.lua`) is its own small code, shared with the author's other addons. TipTrail began as the author's own addon Tag Along, renamed before its first release.

## The game's own art and templates

Used by name while the game runs; none of it is shipped with the addon. All of it belongs to Blizzard Entertainment.

- The minimap button's frame: the game's tracking-button border, background and highlight (file IDs 136430, 136467, 136477).
- The settings window: the templates `ButtonFrameTemplate`, `TabSystemTemplate`, `MinimalSliderWithSteppersTemplate`, `WowStyle1DropdownTemplate`, `UIPanelButtonTemplate`, and on older clients `DefaultPanelTemplate`, `UICheckButtonTemplate` and `UISliderTemplateWithLabels`; the atlases `checkbox-minimal`, `checkmark-minimal` and `Options_HorizontalDivider`; the game's color picker; the tick-box sound.
- The round mask that cuts the icon to fit the minimap button's ring (`Interface\CharacterFrame\TempPortraitAlphaMask`).
- Item icons and quality colors in the gatherer lines, as the game gives them.

## Facts taken from other projects

No code was copied from these. They were read for facts about the client.

- [ForeverAPI](https://github.com/zmarotrix/ForeverAPI) by Maro (MIT): which functions, events and widget methods WoW Forever has, which return secret values, which are restricted in combat, and a dump of the frames the game has at login; and, from its recordings of the game's events, that `PARTY_KILL` often hides who died while `UNIT_LOOT` never does.
- Blizzard's interface code, as published in [wow-ui-source](https://github.com/Gethe/wow-ui-source) (branch `forever`): how the game puts tooltips in its corner (`GameTooltip_SetDefaultAnchor`, `GameTooltip:SetWorldCursor`), how it colors them (`SharedTooltip_SetBackdropStyle`), the tooltip data processor's post-calls, the templates and atlases above.
- The gathering spells' IDs (Skinning, Mining, Herb Gathering and Fishing, every rank) and the fishing bobber's object ID are the game's, as found in public game data. GatherMate2's use of the gathering spells' names and of the name a cast is made on was a pointer to where to look; none of its code or data is used.

## Test tools

- [lupa](https://pypi.org/project/lupa/): runs the addon in Lua 5.1 from Python, in a stand-in client written for these tests.
- [luacheck](https://github.com/lunarmodules/luacheck): static checks of the Lua code.
- [Pillow](https://python-pillow.org/) and [NumPy](https://numpy.org/): draw the icon.
