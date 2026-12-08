# SPDX-License-Identifier: MIT
"""Offline tests for TipTrail.

Each scenario runs in a fresh stand-in client (mock_base.lua plus world.lua: tooltips and their frame art, units and
world objects, gathering spells, loot, Edit Mode, the settings window's templates) with the addon's files loaded in
.toc order.

Needs:  pip install lupa
        Blizzard's UI source (forever)  git clone --branch forever https://github.com/Gethe/wow-ui-source

Usage:  python3 run.py --addon <TipTrail folder> --ui <wow-ui-source>/Interface/AddOns [text in a scenario name]
        --soak N   random steps in the soak scenario (default 1500), --seed S
"""
import argparse, json, pathlib, re, sys
from lupa import lua51

HERE = pathlib.Path(__file__).resolve().parent
parser = argparse.ArgumentParser()
parser.add_argument("--addon", required=True)
parser.add_argument("--ui", required=True)
parser.add_argument("--soak", type=int, default=1500)
parser.add_argument("--seed", type=int, default=7)
parser.add_argument("--globals-out")
parser.add_argument("filter", nargs="?")
args = parser.parse_args()

ADDON = pathlib.Path(args.addon).resolve()
UI = pathlib.Path(args.ui)
tocs = sorted(ADDON.glob("*.toc"))
if len(tocs) != 1:
    sys.exit(f"expected one .toc file in {ADDON}, found {len(tocs)}")
name = tocs[0].stem
toc_text = tocs[0].read_text()
version = re.search(r"^## Version:\s*(\S+)", toc_text, re.M).group(1)
files = [l.strip() for l in toc_text.splitlines() if l.strip() and not l.startswith("#")]

shared = (UI / "Blizzard_SharedXML" / "SharedTooltipTemplates.lua").read_text()
m = re.search(r"^function GameTooltip_SetDefaultAnchor\(tooltip, parent\)\n.*?^end\n", shared, re.S | re.M)
assert m, "GameTooltip_SetDefaultAnchor not found in the UI source"
REAL_SET_DEFAULT_ANCHOR = m.group(0)

mock = (HERE / "mock_base.lua").read_text() + "\n" + (HERE / "world.lua").read_text()
scenarios = (HERE / "scenarios.lua").read_text()


def new_client():
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    g = lua.globals()
    g.REAL_SET_DEFAULT_ANCHOR = REAL_SET_DEFAULT_ANCHOR
    g.TOC_VERSION = version
    g.ADDON_NAME = name
    g.SOAK_STEPS = args.soak
    g.SOAK_SEED = args.seed
    lua.execute(mock)
    t = lua.table()
    for i, f in enumerate(files, 1):
        entry = lua.table()
        entry["name"] = f
        entry["text"] = (ADDON / f).read_text()
        t[i] = entry
    g.ADDON_FILES = t
    lua.execute(scenarios)
    return lua


lua = new_client()
names = list(lua.eval("SCENARIO_NAMES").values())
failed = 0
checks = 0
read, written, methods = set(), set(), set()
for n in names:
    if args.filter and args.filter.lower() not in n.lower():
        continue
    client = new_client()
    result = client.eval("RunScenario")(n)
    ok, count, messages = result
    checks += count
    g = client.globals()
    read |= set(g.M.globalsRead.keys())
    written |= set(g.M.globalsWritten.keys())
    methods |= set(g.M.methodsCalled.keys())
    seen = g.SOAK_SEEN
    if seen is not None:
        print("        soak: " + ", ".join(f"{k} {v}" for k, v in sorted(dict(seen).items())))
    if ok:
        print(f"  ok    {n} ({count})")
    else:
        failed += 1
        print(f"  FAIL  {n} ({count})")
        for msg in messages.values():
            print("        " + str(msg))

print(f"\n{len(names)} scenarios, {checks} checks, {failed} failed")
if args.globals_out:
    json.dump({"read": sorted(read), "written": sorted(written), "methods": sorted(methods)}, open(args.globals_out, "w"), indent=1)
sys.exit(1 if failed else 0)
