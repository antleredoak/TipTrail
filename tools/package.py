# SPDX-License-Identifier: MIT
"""Builds the game package: <package-as>-<version>.zip with one <package-as>/ folder in it.

What goes in: every file of the addon except what .pkgmeta's "ignore" lists and anything whose name starts with a dot
(.git, .github, .luacheckrc ...). The same files the CurseForge packager would take.

So that CurseForge's zip (built by its own packager from the release tag) holds the same files as this one, it refuses
when a file going in holds one of the packager's replacement keywords (@project-version@, --@debug@ and the like:
CurseForge's packager would rewrite them), or when the changelog .pkgmeta names for CurseForge is missing (CurseForge
would quietly use a list of commits instead).

The zip holds the same entries for the same files: in name order, one fixed date, the same permissions. (The
compressed bytes may differ between machines with different zlib builds; the files unzipped are the same.)

Usage:  python3 tools/package.py [--addon .] [--out dist]     writes dist/TipTrail-1.0.0.zip, prints its path
        python3 tools/package.py --version                     prints the .toc's version and nothing else
"""
import argparse, pathlib, re, sys, zipfile

parser = argparse.ArgumentParser()
parser.add_argument("--addon", default=".")
parser.add_argument("--out", default="dist")
parser.add_argument("--version", action="store_true", help="print the version and stop")
args = parser.parse_args()

ADDON = pathlib.Path(args.addon).resolve()
tocs = sorted(ADDON.glob("*.toc"))
if len(tocs) != 1:
    sys.exit(f"expected one .toc file in {ADDON}, found {len(tocs)}")
match = re.search(r"^## Version:\s*(\S+)\s*$", tocs[0].read_text(encoding="utf-8"), re.M)
if not match:
    sys.exit(f"{tocs[0].name} has no '## Version:' line")
VERSION = match.group(1)
if args.version:
    print(VERSION)
    sys.exit(0)


def read_pkgmeta(path):
    """The keys this project's .pkgmeta uses: package-as, the ignore list, and manual-changelog's file
    ("manual-changelog: FILE", or "manual-changelog:" with "filename: FILE" under it)."""
    name, ignore, changelog, section = tocs[0].stem, [], None, None
    if not path.exists():
        return name, ignore, changelog
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if "\t" in line[: len(line) - len(line.lstrip())]:
            sys.exit(f"{path.name}: a tab in the indentation (YAML wants spaces): {line!r}")
        key, _, value = line.strip().partition(":")
        value = value.split(" #", 1)[0].strip()
        if not line.startswith((" ", "-")):
            section = key.strip()
            if section == "package-as":
                name = value
            elif section == "manual-changelog" and value:
                changelog = value
        elif section == "ignore" and line.strip().startswith("- "):
            ignore.append(line.strip()[2:].split(" #", 1)[0].strip().strip("/"))
        elif section == "manual-changelog" and key.strip() == "filename":
            changelog = value
    return name, ignore, changelog


NAME, IGNORE, CHANGELOG = read_pkgmeta(ADDON / ".pkgmeta")
if CHANGELOG and not (ADDON / CHANGELOG).is_file():
    sys.exit(f".pkgmeta names {CHANGELOG} as the changelog for CurseForge, but there is no such file")


def wanted(rel):
    parts = rel.parts
    if any(p.startswith(".") for p in parts) or any(p == "__pycache__" for p in parts):
        return False
    text = rel.as_posix()
    return not any(text == i or text.startswith(i + "/") for i in IGNORE)


files = sorted(p.relative_to(ADDON) for p in ADDON.rglob("*") if p.is_file() and wanted(p.relative_to(ADDON)))
if not any(f.suffix == ".toc" for f in files):
    sys.exit("the package would have no .toc")

# CurseForge's packager rewrites these in the files it packages (its "replacement tokens").
KEYWORDS = re.compile(
    rb"@(?:file|project)-[a-z-]+@"
    rb"|@(?:end-)?(?:non-)?(?:debug|alpha|retail|classic|version-[a-z-]+)@"
    rb"|@(?:end-)?do-not-package@|@localization\(")
found = [f"{rel.as_posix()}: {m.group().decode()}" for rel in files
         if rel.suffix != ".tga" for m in [KEYWORDS.search((ADDON / rel).read_bytes())] if m]
if found:
    sys.exit("CurseForge's packager would rewrite these, so its zip would differ from this one:\n  " + "\n  ".join(found))

out = pathlib.Path(args.out)
out.mkdir(parents=True, exist_ok=True)
zip_path = out / f"{NAME}-{VERSION}.zip"
with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for rel in files:
        info = zipfile.ZipInfo(f"{NAME}/{rel.as_posix()}", date_time=(2026, 1, 1, 0, 0, 0))
        info.external_attr = 0o644 << 16
        info.compress_type = zipfile.ZIP_DEFLATED
        z.writestr(info, (ADDON / rel).read_bytes())
print(zip_path)
