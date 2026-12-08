# SPDX-License-Identifier: MIT
"""Prints one version's notes from CHANGELOG.md: the lines under its "## <version>" heading, up to the next "## ".

Fails when the version has no entry, so a release cannot go out without notes.

Usage:  python3 tools/release_notes.py 1.1.0 [--changelog CHANGELOG.md]
"""
import argparse, pathlib, re, sys

parser = argparse.ArgumentParser()
parser.add_argument("version")
parser.add_argument("--changelog", default="CHANGELOG.md")
args = parser.parse_args()

text = pathlib.Path(args.changelog).read_text(encoding="utf-8")
heading = re.compile(r"^##\s+" + re.escape(args.version) + r"(\s|$)", re.M)
start = heading.search(text)
if not start:
    sys.exit(f"{args.changelog} has no '## {args.version}' entry")
rest = text[start.end():]
following = re.search(r"^##\s", rest, re.M)
body = (rest[: following.start()] if following else rest).strip("\n")
# The heading's own line ends with the date: keep it as the first line of the notes.
first_line = text[start.start():].splitlines()[0]
date = re.search(r"\(([^)]+)\)", first_line)
lines = body.splitlines()
if lines and lines[0].lstrip().startswith("("):
    lines = lines[1:]
notes = "\n".join(lines).strip()
if not notes:
    sys.exit(f"the '## {args.version}' entry in {args.changelog} is empty")
if date:
    notes = f"Released {date.group(1)}.\n\n{notes}"
print(notes)
