# SPDX-License-Identifier: MIT
"""Static checks for an addon against the WoW Forever client.

Checks that every global, C_ namespace call, widget method, template, font
object, event and SOUNDKIT key the addon names exists in the client, per
ForeverAPI's api.json (verified in game) and Blizzard's UI source (branch
forever). Also checks that MinimapButton.lua is byte-identical to the shared
copy (--shared), and adds the globals the test run actually touched (from
run.py --globals-out).

With --dump (a ForeverAPI client dump, dumps/<version>/<date>.json.gz): every
frame of the game the addon reads by name (the tooltips it colors, the ones it
reads lines from, the game's windows it uses) must be one the real client had
at login, or one made later by the game's own load-on-demand addons (named in
the UI source).

Usage:  python3 static.py --addon <TipTrail> --api <ForeverAPI>/docs/api.json
            --ui <wow-ui-source>/Interface/AddOns --shared <ClearView>/MinimapButton.lua
            [--dump <ForeverAPI>/dumps/<version>/<date>.json.gz] [--globals /tmp/globals.json]
"""
import argparse, gzip, json, pathlib, re, sys

p = argparse.ArgumentParser()
p.add_argument("--addon", required=True)
p.add_argument("--api", required=True)
p.add_argument("--ui", required=True)
p.add_argument("--shared")
p.add_argument("--globals")
p.add_argument("--dump")
a = p.parse_args()

ADDON = pathlib.Path(a.addon).resolve()
API = json.load(open(a.api))
UI = pathlib.Path(a.ui)
problems = []
checked = set()
later = []

tocs = sorted(ADDON.glob("*.toc"))
if len(tocs) != 1:
    raise SystemExit(f"expected one .toc file in {ADDON}, found {len(tocs)}")
toc = tocs[0].read_text()
files = [l.strip() for l in toc.splitlines() if l.strip() and not l.startswith("#")]
sources = {f: (ADDON / f).read_text() for f in files}

# ---------------------------------------------------------------- the client
functions = API["functions"]
namespaces = {k.split(".")[0] for k in functions if "." in k}
widget_methods = set()
for w in API["widgets"].values():
    widget_methods |= set((w.get("methods") or {}).keys())
events = set(API["events"].keys())

ui_text = {}
for path in UI.rglob("*"):
    if path.suffix in (".lua", ".xml") and "APIDocumentation" not in str(path):
        try:
            ui_text[path] = path.read_text(errors="replace")
        except Exception:
            pass
ui_lua = "\n".join(t for pth, t in ui_text.items() if pth.suffix == ".lua")
ui_xml = "\n".join(t for pth, t in ui_text.items() if pth.suffix == ".xml")
ui_globals = set(re.findall(r"^function ([A-Za-z_][A-Za-z0-9_]*)\s*\(", ui_lua, re.M))
ui_globals |= set(re.findall(r"^([A-Za-z_][A-Za-z0-9_]*)\s*=", ui_lua, re.M))
ui_globals |= set(re.findall(r'<[A-Za-z]+ name="([A-Za-z_][A-Za-z0-9_]*)"', ui_xml))
ui_methods = set(re.findall(r"^function [A-Za-z_][A-Za-z0-9_.]*[:.]([A-Za-z_][A-Za-z0-9_]*)\s*\(", ui_lua, re.M))
ui_templates = set(re.findall(r'name="([A-Za-z_][A-Za-z0-9_]*)"[^>]*virtual="true"', ui_xml))
ui_fonts = set(re.findall(r'<Font(?:Family)? name="([A-Za-z_][A-Za-z0-9_]*)"', ui_xml))

LUA51 = set("""assert collectgarbage error getmetatable ipairs next pairs pcall print rawequal rawget rawset
select setmetatable tonumber tostring type unpack xpcall math string table _G loadstring setfenv getfenv
coroutine os debug""".split())
# Lua extras the game provides (from its Lua docs / used throughout the UI source)
GAME_LUA = set("strtrim tinsert tremove wipe time date strsplit strjoin format geterrorhandler seterrorhandler hooksecurefunc securecallfunction issecretvalue".split())
# Made by the client itself, not by the UI source.
ENGINE = {"UIParent", "WorldFrame", "Enum"}

# The addon's own globals: its saved variables and slash command names.
own_globals = {"SlashCmdList"}
m = re.search(r"^## SavedVariables:\s*(.+)$", toc, re.M)
if m:
    own_globals |= {v.strip() for v in m.group(1).split(",")}
for code in sources.values():
    own_globals |= set(re.findall(r"^(SLASH_[A-Z0-9_]+)\s*=", code, re.M))


def exists_global(name):
    return (name in LUA51 or name in GAME_LUA or name in ENGINE or name in functions or name in namespaces
            or name in ui_globals or name in own_globals)


# ---------------------------------------------------------------- the addon
KEYWORDS = set("and break do else elseif end false for function if in local nil not or repeat return then true until while".split())


def strip(code):
    code = re.sub(r"--\[(=*)\[.*?\]\1\]", "", code, flags=re.S)
    code = re.sub(r"--[^\n]*", "", code)
    code = re.sub(r'"(?:\\.|[^"\\])*"', '""', code)
    code = re.sub(r"'(?:\\.|[^'\\])*'", "''", code)
    return code


for fname, code in sources.items():
    raw = code
    code = strip(code)
    locals_ = set(re.findall(r"\blocal\s+function\s+([A-Za-z_]\w*)", code))
    for names in re.findall(r"\blocal\s+([A-Za-z_][\w\s,]*?)(?:=|\n)", code):
        locals_ |= {n.strip() for n in names.split(",") if n.strip()}
    for params in re.findall(r"function\s*[\w.:]*\s*\(([^)]*)\)", code):
        locals_ |= {n.strip() for n in params.split(",") if n.strip() and n.strip() != "..."}
    for names in re.findall(r"\bfor\s+([\w\s,]+?)\s*(?:=|\bin\b)", code):
        locals_ |= {n.strip() for n in names.split(",")}
    for m in re.finditer(r"(?<![.:\w])([A-Za-z_]\w*)", code):
        name = m.group(1)
        if name in KEYWORDS or name in locals_ or name == "self":
            continue
        # table constructor keys: name = value inside braces
        after = code[m.end():m.end() + 3]
        if re.match(r"\s*=[^=]", after) and code[:m.start()].rstrip().endswith(("{", ",")):
            continue
        checked.add(name)
        if not exists_global(name):
            problems.append(f"{fname}: global '{name}' is not known in the client")
    # C_ namespace members
    for ns_, member in re.findall(r"\b(C_\w+)\.(\w+)", code):
        checked.add(f"{ns_}.{member}")
        if f"{ns_}.{member}" not in functions:
            problems.append(f"{fname}: {ns_}.{member} is not in api.json")
    # Enum values
    for enum, field in re.findall(r"Enum\.(\w+)(?:\.(\w+))?", code):
        checked.add(f"Enum.{enum}")
        e = API["enums"].get(enum)
        if not e:
            problems.append(f"{fname}: Enum.{enum} is not in api.json")
        elif field and field not in {f["Name"] for f in e["fields"]}:
            problems.append(f"{fname}: Enum.{enum}.{field} is not in api.json")
    # widget methods
    for method in set(re.findall(r":([A-Za-z_]\w*)\s*\(", code)):
        checked.add(":" + method)
        if method not in widget_methods and method not in ui_methods:
            problems.append(f"{fname}: method :{method} is not a widget method or a UI source method")
    # templates and font objects
    for tmpl in re.findall(r'(?:CreateFrame|TryFrame)\("\w+",\s*[^,()\n]+,\s*[^,()\n]+,\s*"(\w+)"\)', raw):
        checked.add("template " + tmpl)
        if tmpl not in ui_templates:
            problems.append(f"{fname}: template {tmpl} is not in the UI source")
    for font in set(re.findall(r'"(Game\w*Font\w*|GameFont\w+)"', raw)):
        checked.add("font " + font)
        if font not in ui_fonts:
            problems.append(f"{fname}: font object {font} is not in the UI source")
    for ev in set(re.findall(r'ns\.On\("(\w+)"', raw)):
        checked.add("event " + ev)
        if ev not in events:
            problems.append(f"{fname}: event {ev} is not in api.json")
    for key in set(re.findall(r"SOUNDKIT\.(\w+)", raw)):
        checked.add("SOUNDKIT." + key)
        if not re.search(r"\b" + key + r"\s*=", ui_lua):
            problems.append(f"{fname}: SOUNDKIT.{key} is not in the UI source")
    # The game's functions the addon hooks: by name in KEY_HOOKS ({ owner = "X", name = "Y" }),
    # or in a hooksecurefunc call. A global function, or a method of the game's.
    for owner, name in set(re.findall(r'\{\s*(?:owner\s*=\s*"(\w+)",\s*)?name\s*=\s*"(\w+)",\s*press', raw)):
        checked.add(f"hook {owner + ':' if owner else ''}{name}")
        if owner and owner not in ui_globals:
            problems.append(f"{fname}: hooked table {owner} is not in the UI source")
        if owner and name not in ui_methods:
            problems.append(f"{fname}: hooked method {owner}.{name} is not in the UI source")
        if not owner and name not in ui_globals:
            problems.append(f"{fname}: hooked function {name} is not in the UI source")
    for name in set(re.findall(r'hooksecurefunc[,(]\s*"(\w+)"', raw)):
        checked.add("hook " + name)
        if name not in ui_globals:
            problems.append(f"{fname}: hooked function {name} is not in the UI source")
    for name in set(re.findall(r'hooksecurefunc[,(]\s*\w+,\s*"(\w+)"', raw)):
        checked.add("hook :" + name)
        if name not in widget_methods and name not in ui_methods:
            problems.append(f"{fname}: hooked method {name} is not a widget method or a UI source method")
    # Methods called through ns.Call(object.Method, ...): as widget methods above.
    for method in set(re.findall(r"ns\.Call\(\w+\.([A-Z]\w*)", code)):
        checked.add(":" + method)
        if method not in widget_methods and method not in ui_methods:
            problems.append(f"{fname}: method .{method} is not a widget method or a UI source method")
    # The keys the game gives its frames (parentKey) that the addon reads.
    for block in re.findall(r"parentKeys\s*=\s*\{([^}]*)\}", raw):
        for key in re.findall(r'"(\w+)"', block):
            checked.add("parentKey " + key)
            if f'parentKey="{key}"' not in ui_xml:
                problems.append(f"{fname}: no frame has parentKey {key} in the UI source")
    for key in set(re.findall(r'rawget\(\w+, "(\w+)"\)', raw)):
        checked.add("field " + key)
        if f'parentKey="{key}"' not in ui_xml and not re.search(r"[.\s]" + key + r"\s*=[^=]", ui_lua):
            problems.append(f"{fname}: no frame or table of the game has a field {key} in the UI source")
    # frames and functions of the game read through _G
    for g in set(re.findall(r"_G\.(\w+)", raw)):
        checked.add("_G." + g)
        if g in ("LeaPlusDB", "GetMinimapShape"):
            continue  # read only if present: another addon's settings; the optional minimap shape hook
        if g not in ui_globals and g not in functions:
            problems.append(f"{fname}: _G.{g} is not in the UI source")

# The .toc's icon: a file of the addon must be there (a game icon is the game's business).
m = re.search(r"^## IconTexture:\s*(\S+)\s*$", toc, re.M)
if m:
    parts = m.group(1).replace("/", "\\").split("\\")
    checked.add("icon " + m.group(1))
    if len(parts) > 3 and parts[0].lower() == "interface" and parts[1].lower() == "addons":
        # In the game the folder is named as the .toc is (a clone may sit in a folder of any name).
        if parts[2] != tocs[0].stem:
            problems.append(f".toc: IconTexture points into another addon's folder ({parts[2]})")
        rel = ADDON.joinpath(*parts[3:])
        if not any(rel.with_name(rel.name + ext).exists() for ext in (".tga", ".blp")):
            problems.append(f".toc: IconTexture {m.group(1)} is not in the addon folder (.tga or .blp)")

# Textures shipped with the addon, and the game's console variables.
cvars = set(API.get("cvars", {}).keys())
for fname, code in sources.items():
    for name in set(re.findall(r'(?:Media\(|MEDIA \.\. )"([A-Za-z0-9_-]+)"', code)):
        checked.add("texture " + name)
        if not (ADDON / "Media" / (name + ".tga")).exists() and not (ADDON / "Media" / (name + ".blp")).exists():
            problems.append(f"{fname}: texture Media/{name} is not in the addon folder")
    for name in set(re.findall(r'"(nameplate[A-Z][A-Za-z]+)"', code)):
        checked.add("cvar " + name)
        if name not in cvars:
            problems.append(f"{fname}: console variable {name} is not in api.json")

# The globals the test run actually read.
if a.globals:
    touched = json.load(open(a.globals))
    for name in touched["read"]:
        checked.add(name)
        if not exists_global(name) and name not in ("Minimap",):
            problems.append(f"run: global '{name}' read during the tests is not known in the client")
    for name in touched["written"]:
        if name not in own_globals:
            problems.append(f"run: global '{name}' written by the addon")

# The shared minimap button file.
if a.shared:
    mine = (ADDON / "MinimapButton.lua").read_bytes()
    theirs = pathlib.Path(a.shared).read_bytes()
    checked.add("MinimapButton.lua")
    if mine != theirs:
        problems.append("MinimapButton.lua differs from the shared copy")

# Frames of the game named in strings: each part's frames, the setup windows.
if a.dump:
    dump = json.load(gzip.open(a.dump))
    client = dump["globals"]
    names = set()
    for fname, code in sources.items():
        for block in re.findall(r"(?:frames|hover)\s*=\s*\{([^}]*)\}", code):
            names |= set(re.findall(r'"([A-Za-z_]\w*)"', block))
        for block in re.findall(r"SETUP_WINDOWS\s*=\s*\{([^}]*)\}", code):
            names |= set(re.findall(r'"([A-Za-z_]\w*)"', block))
        for block in re.findall(r"TOOLTIPS\s*=\s*\{([^}]*)\}", code):
            names |= set(re.findall(r'"([A-Za-z_]\w*)"', block))
        # The tooltip's first line, read by name ("GameTooltip" .. "TextLeft1").
        if '"TextLeft1"' in code:
            names.add("GameTooltipTextLeft1")
        names |= set(re.findall(r"_G\.([A-Z]\w+Frame|[A-Z]\w+Container)\b", code))
        names |= set(re.findall(r'list\[#list \+ 1\] = "(\w+)"', code))
    for name in sorted(names):
        checked.add("frame " + name)
        if str(client.get(name, "")).startswith("o:"):
            continue
        if name in ui_globals:
            later.append(name)
            continue
        problems.append(f"frame {name} is not in the client (dump) nor the UI source")
    # The chat windows the client had at login: ChatFrame1.. with Tab and EditBox.
    for suffix in ("", "Tab", "EditBox"):
        checked.add("frame ChatFrame1" + suffix)
        if not str(client.get("ChatFrame1" + suffix, "")).startswith("o:"):
            problems.append(f"ChatFrame1{suffix} is not in the client")

# Event names in strings (lists of events registered in a loop), and game
# functions named in strings (looked up through _G).
for fname, code in sources.items():
    for s in set(re.findall(r'"([A-Z][A-Z0-9]*_[A-Z0-9_]+)"', code)):
        if s.startswith("ANCHOR_"):
            continue  # anchor types
        if s.endswith("_"):  # an events' prefix ("CHAT_MSG_"): some event must start with it
            checked.add("event prefix " + s)
            if not any(e.startswith(s) for e in events):
                problems.append(f"{fname}: no event in api.json starts with \"{s}\"")
            continue
        checked.add("event " + s)
        if s not in events:
            problems.append(f"{fname}: \"{s}\" is not an event in api.json")
    # The game's EventRegistry callbacks the addon listens for: the UI source must trigger them.
    for s in set(re.findall(r'RegisterCallback\("([\w.]+)"', code)):
        checked.add("callback " + s)
        if not re.search(r'TriggerEvent\("' + re.escape(s) + '"', ui_lua):
            problems.append(f"{fname}: no TriggerEvent(\"{s}\") in the UI source")
    # The game's helper tables' functions (ChatFrameUtil.GetActiveWindow): defined in the UI source.
    for tbl, fn in set(re.findall(r"\b(\w+Util)\.([A-Z]\w+)", code)):
        checked.add(tbl + "." + fn)
        if not re.search(r"function " + tbl + r"\." + fn + r"\b", ui_lua):
            problems.append(f"{fname}: {tbl}.{fn} is not defined in the UI source")
    for s in set(re.findall(r'"((?:Is|Get|Has|Unit)[A-Z]\w+)"', code)):
        checked.add(s)
        if s not in functions and s not in widget_methods and s not in ui_methods:
            problems.append(f"{fname}: function or method \"{s}\" is not in api.json or the UI source")

for pr in sorted(set(problems)):
    print("  " + pr)
if later:
    print("  made later by the game (load on demand, not in the login dump): " + ", ".join(sorted(set(later))))
print(f"{len(checked)} names checked, {len(set(problems))} problems")
sys.exit(1 if problems else 0)
