<p align="center"><img src="docs/logo.png" width="128" alt="TipTrail icon"></p>

# TipTrail

Your tooltips follow the mouse cursor instead of sitting in the corner of the screen. Stick, glide or stay; pick the side, the distance and the colors. The **Gatherer** preset shows what creatures skin for and what fishing pools, veins and herbs give, learned from your own loot.

Made for **World of Warcraft: Forever** (interface 16001).

## Features

- **Tooltips that follow.** Every tooltip the game would put in its corner (creatures, players and objects in the world, unit frames, the minimap, bars) sits beside the cursor instead:
  - **Stick**: moves with the cursor, no delay;
  - **Glide**: trails a little behind and catches up, smoothly;
  - **Stay**: opens beside the cursor and holds still.
- **Where it sits.** Eight sides round the cursor (a 3 x 3 picker), a distance from 0 to 80, and flipping to the other side of the cursor near the screen's edges.
- **Which tooltips.** Every corner tooltip, or only things in the world. Tooltips the game puts elsewhere (action buttons, bags) are never moved.
- **In combat too**, or only out of combat.
- **The look.** Your own background color and border color, each with its opacity, or the game's own look. Item comparisons and the tooltip of an item link clicked in chat get the same colors; items with a special style of their own keep it.
- **Presets**: **Default** (the game's look, nothing added), **Gatherer** (the gatherer lines on an earthy tint), **Dark** (near-black and solid), **Glass** (dark and see-through). Change anything afterwards and it is **Custom**.
- **Kills and drops.** Under a creature you or your group killed: how many times, how many of those corpses you looted, and the three items they held most often, each with how often. Each item's name and its share are in the item's quality color (grey, white, green, blue, purple):

  ```
  Kills                    42, 35 looted
    Linen Cloth                 38%
    Ruined Pelt                 31%
    Worn Mail Belt               3%
  ```

- **The Gatherer lines.** Under a creature's tooltip, what it skins for; under a fishing pool's, a vein's or an herb's, what it gives. The three most common items, each with how often it came:

  ```
  Skinning                 23 skins
    Light Leather               72%
    Light Hide                  18%
    Ruined Leather Scraps       13%
  ```

  A beast you have not skinned yet shows what similar creatures gave (the same creature type, two levels either side), or "not skinned yet".
- **Learned from your own loot.** The game tells addons nothing about drop rates, so TipTrail notes the creatures you kill and what their corpses hold, and what your skinning, fishing, mining and herb gathering give you. The more you play, the better the numbers.
- **Numbers from all characters, or one.** Everything is noted twice: for all your characters together, and for the character that looted it. **Numbers from** (on the Loot tab, or `/trail numbers all` and `/trail numbers character`) picks which the lines show.
- **Settings for all characters, or one.** At the top of the settings window, **Settings for** picks **All characters** (the same on every character of your account, as before) or **This character**: that character keeps its own, starting as a copy of the shared ones.
- **What is learned is kept.** Through every update of TipTrail, and `/trail reset` leaves it alone. Only **Forget** (in the window, two clicks, or `/trail forget yes`) clears it.
- A settings window in the game's own style, with three tabs (Following, Look, Loot) and a box to point at to try your settings.

## Install

- From **CurseForge**: install it for the **Forever** game version.
- From **GitHub**: download `TipTrail-<version>.zip` from the [Releases](https://github.com/antleredoak/TipTrail/releases) page and unzip it into the folder below.
- By hand: put the `TipTrail` folder in `World of Warcraft\_forever_\Interface\AddOns`, then start the game (or restart it if it was running).

## Use

- **Click** the minimap button for the settings; **right-click** it to turn following on or off. Drag it to move it round the minimap.
- About five seconds after your first login, one line in chat tells you this.
- For the Gatherer lines, pick the **Gatherer** preset (Look tab), or tick **Show gatherer lines** (Loot tab). Then skin, fish, mine and pick herbs as you always do.

### Commands

`/trail` or `/tiptrail`:

| Command | What it does |
|---|---|
| `/trail` | Opens the settings window |
| `/trail on`, `off` | Tooltips follow the cursor, or sit in the corner as usual |
| `/trail stick`, `glide`, `stay` | How it follows |
| `/trail side <where>` | Where it sits: `topleft`, `top`, `topright`, `left`, `right`, `bottomleft`, `bottom`, `bottomright` (also `tl`, `br`, `bottom right` and the like) |
| `/trail flip on`, `off` | Goes to the other side of the cursor near the screen's edges |
| `/trail distance <0 to 80>` | How far from the cursor |
| `/trail only all`, `world` | Every corner tooltip, or only things in the world |
| `/trail combat on`, `off` | Keeps following during combat |
| `/trail preset <name>` | `default`, `gatherer`, `dark` or `glass` |
| `/trail look on`, `off` | Your own colors, or the game's |
| `/trail background #rrggbb` | The background's color; `/trail background opacity <0 to 100>` its opacity |
| `/trail border #rrggbb` | The border's color; `/trail border opacity <0 to 100>` its opacity |
| `/trail kills on`, `off` | The kill lines under creatures: kills, corpses looted, the three most common drops |
| `/trail gatherer on`, `off` | The gatherer lines under creatures, pools, veins and herbs |
| `/trail learn on`, `off` | Notes your kills and what your corpses, skinning, fishing, mining and herbs give you |
| `/trail numbers all`, `character` | The lines show what all your characters learned, or this character alone |
| `/trail learned` | What has been learned so far |
| `/trail forget` | Asks first; `/trail forget yes` clears what is shown: with Numbers from all characters, everything on every character; with this character, its own only |
| `/trail profile all`, `character` | Settings shared by all your characters, or this character's own |
| `/trail minimap on`, `off` | Shows or hides the minimap button |
| `/trail status` | The current settings |
| `/trail reset` | Every setting back to how it came (what was learned stays; only the settings in use: this character's own, or the shared ones) |
| `/trail debug` | What to send when something is wrong |
| `/trail help` | The list of commands |

## How the numbers are learned

- **Kills**: the combat log is closed to addons, so TipTrail notices a kill when the game says you, your pet or your group killed something, or when a corpse you may loot appears, or when you loot one. Each creature counts once.
- **Drops**: every corpse you loot (once, however often you open it), with the items it held (coins aside). Pick Pocket, chests and containers are left out. A drop's share is out of the corpses you looted, not out of the kills: a kill whose corpse held nothing for you is counted only when the game names who died (it hides that at times), so the kills may be a few short.
- **Skinning, mining, herbs**: you cast the gathering spell, then the loot opens. A skin is noted for that kind of creature; a vein or herb by its name, as the game names it when you cast on it.
- **Fishing**: the game says when loot is a catch. A catch from your fishing bobber is open water (noted by zone, for later); from a fishing pool, it is noted for that pool. The pool's name is learned from what you point at while you fish it: the thing you point at last, just before the catch, is taken to be your bobber, and the others get a vote for the pool's name. Point at the pool once while you fish it and its lines show from then on.
- A percentage is how many of your skins (or catches, or gatherings) had that item at least once. The count beside the title says how many that is out of.
- Everything is noted for all your characters together and for each one apart: Numbers from picks which the lines show.

## What the game allows

- Tooltips are moved only by `ClearAllPoints` and `SetPoint`, after the game has put them in its corner. TipTrail never sets a tooltip's owner, shows it or hides it, so the game's own handling of tooltips (and of secret values in combat) stays as it was. A tooltip another addon places itself is left to that addon.
- **Leatrix Plus** can move world tooltips to the cursor too (Interface > Enhance tooltip > Anchor). When both try, Leatrix Plus wins for those, and TipTrail says once how to hand them over: set that Anchor to None.
- Only colors are changed for the look (the background and border of the tooltip's frame art), never its size, place or lines.
- In some instances the game hides from addons who a creature is. Then no lines are added.
- The game sometimes hides who died from addons. A kill that left you something to loot is always counted (the game never hides that a corpse has loot for you); one that left nothing is counted only when the game names it.
- The game tells addons nothing about drop rates. Every number is from your own loot, so a creature you have skinned twice has only two skins behind its numbers (the count says so).

## Privacy

TipTrail saves only its own data, account-wide, in `TipTrailDB` in your SavedVariables folder: its settings, where the minimap button sits, the same again for each character that has its own (under its name and realm), what your kills and gathering gave you, for all your characters and for each one (item IDs and names, creature IDs and names, the names of veins, herbs and pools, counts), and the last 20 errors it met (for `/trail debug`). It sends nothing anywhere: no chat messages, no addon messages, no network.

## Development

The `tests` folder runs the addon in a stand-in client, offline (it is left out of the package, as are `docs`, `tools` and the dot-files):

- `run.py`: every scenario, plus a random soak. Needs Python 3 and [lupa](https://pypi.org/project/lupa/) (Lua 5.1).
- `static.py`: checks every function, widget method, template, font, event and texture the addon names against the client, using [ForeverAPI](https://github.com/zmarotrix/ForeverAPI) and Blizzard's UI source ([wow-ui-source](https://github.com/Gethe/wow-ui-source), branch `forever`).
- `mutate.py`: breaks one line at a time and checks the suite notices.
- `make_textures.py`: draws the icon; `--check` compares it with the shipped file, and `--png docs/logo.png` writes the 512 px logo.

The tools are pinned in `tests/requirements.txt`. The game's API and UI source go next to the repository, not in it:

```
pip install -r tests/requirements.txt
git clone --depth 1 https://github.com/zmarotrix/ForeverAPI ../ForeverAPI
git clone --depth 1 --branch forever https://github.com/Gethe/wow-ui-source ../wow-ui-source
python3 tests/run.py --addon . --ui ../wow-ui-source/Interface/AddOns
python3 tests/static.py --addon . --api ../ForeverAPI/docs/api.json --ui ../wow-ui-source/Interface/AddOns
python3 tests/mutate.py --addon . --ui ../wow-ui-source/Interface/AddOns
luacheck .
python3 tools/package.py          # dist/TipTrail-<version>.zip, the files players install
```

**Saved data rule:** the saved variable is `TipTrailDB` and stays so. What was learned lives in `TipTrailDB.learned` (all characters) and `TipTrailDB.characters["Name - Realm"].learned` (each character), each with its own layout number (`version`). A change to that layout adds a step to `MIGRATIONS` in `Learn.lua` that carries the old layout over; nothing ever clears it but Forget. A newer layout than a version knows is left untouched by that version.

### Builds and releases

`main` changes only through pull requests. GitHub Actions (`.github/workflows/build.yml`) runs all of the above on every pull request into `main` and again on every merge: the scenarios, two 10,000-step soaks, the check against the client, luacheck, the icon check, the zip built and tested again unzipped, and the mutation tests. A pull request can be merged once *Tests and package* and *Mutation tests* have passed. The zip is kept with each run, and each run's page sums up the numbers.

To release:

1. On a branch, raise `## Version:` in `TipTrail.toc` and add a `## <version> (<date>)` entry at the top of `CHANGELOG.md`.
2. Open a pull request into `main`. Once the tests pass, the workflow pushes the tag `v<version>-alpha.<n>` (a new one for each new push to the pull request), CurseForge builds an alpha file from it, and a comment on the pull request says how to get it: in the CurseForge app, right-click TipTrail, *Release Type*, *Alpha*; or the zip from the run.
3. Try the alpha in game, then merge. The workflow tests `main` again, pushes the tag `v<version>` and publishes a GitHub release on it, with the zip and the changelog entry as its notes; CurseForge builds the release from that tag.

A version that is released already is not released again: a pull request that does not raise the version makes no alpha, and merging it releases nothing.

CurseForge builds its own files from those tags: the repository's webhook calls CurseForge's packager on every push, and the packager packages pushed tags only (a tag with `alpha` in its name is an alpha, one with `beta` a beta, any other a release). It follows `.pkgmeta`: the `TipTrail` folder, without `tests`, `docs`, `tools` and the dot-files, with `CHANGELOG.md` as the file's changelog. `tools/package.py` follows the same rules and refuses a file holding one of the packager's replacement keywords (the words between two `@` signs in [CurseForge's packaging guide](https://support.curseforge.com/support/solutions/articles/9000197281-automatic-packaging)), so both zips hold the same files. The `## Interface: 16001` line is what marks the file for WoW Forever.

## License and credits

MIT; see [LICENSE](LICENSE). Credits are in [CREDITS.md](CREDITS.md).

World of Warcraft and Blizzard Entertainment are trademarks or registered trademarks of Blizzard Entertainment, Inc. in the U.S. and/or other countries. TipTrail is not affiliated with or endorsed by Blizzard Entertainment.
