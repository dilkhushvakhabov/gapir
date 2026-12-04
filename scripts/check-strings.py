#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Checks Localizable.xcstrings against the strings the Swift compiler found in the code.

Reports strings used in code that have no English translation, catalog entries no code uses
any more, and translations whose format specifiers (%@, %lld) differ from the source.

    xcodebuild -project Gapir.xcodeproj -scheme Gapir -derivedDataPath build build
    scripts/check-strings.py            # reads build/, exits 1 if anything is wrong
"""
import glob
import json
import os
import re
import sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
build = sys.argv[1] if len(sys.argv) > 1 else os.path.join(root, "build")
catalog_path = os.path.join(root, "Gapir", "Resources", "Localizable.xcstrings")

pattern = os.path.join(build, "Build", "Intermediates.noindex", "Gapir.build", "*", "Gapir.build",
                       "Objects-normal", "*", "*.stringsdata")
files = glob.glob(pattern)
if not files:
    sys.exit(f"no .stringsdata under {build}: build the app first")

used = set()
for path in files:
    with open(path, encoding="utf-8") as handle:
        for entries in json.load(handle).get("tables", {}).values():
            used.update(entry["key"] for entry in entries)

with open(catalog_path, encoding="utf-8") as handle:
    strings = json.load(handle)["strings"]

specifier = re.compile(r"%(?:\d+\$)?(?:lld|ld|d|@|%)")


def english(key):
    unit = strings[key].get("localizations", {}).get("en", {}).get("stringUnit", {})
    return unit.get("value") if unit.get("state") == "translated" else None


missing = sorted(key for key in used if key not in strings or english(key) is None)
stale = sorted(key for key in strings if key not in used)
mismatched = sorted(
    key for key in used & strings.keys()
    if english(key) is not None and sorted(specifier.findall(key)) != sorted(specifier.findall(english(key)))
)

print(f"{len(used)} strings in code, {len(strings)} in the catalog")
for title, keys in (("No English translation", missing), ("Not used in code any more", stale),
                    ("Format specifiers differ", mismatched)):
    if keys:
        print(f"\n{title}:")
        for key in keys:
            print(f"  {key!r}")
sys.exit(1 if missing or stale or mismatched else 0)
