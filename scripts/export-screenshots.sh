#!/usr/bin/env bash
# Copies the screenshots attached by the UI tests out of an .xcresult bundle.
# usage: export-screenshots.sh <Tests.xcresult> <output dir>
set -euo pipefail

RESULT="${1:?path to .xcresult}"
OUT="${2:?output directory}"
rm -rf "$OUT"
mkdir -p "$OUT/raw"
xcrun xcresulttool export attachments --path "$RESULT" --output-path "$OUT/raw"

python3 - "$OUT/raw" "$OUT" <<'PY'
import json
import os
import re
import shutil
import sys

raw, out = sys.argv[1], sys.argv[2]
with open(os.path.join(raw, "manifest.json"), encoding="utf-8") as f:
    manifest = json.load(f)

def attachments(node, test=""):
    if isinstance(node, dict):
        test = node.get("testIdentifier", test)
        if "exportedFileName" in node:
            yield node, test
        for value in node.values():
            yield from attachments(value, test)
    elif isinstance(node, list):
        for value in node:
            yield from attachments(value, test)

count = 0
for item, test in attachments(manifest):
    name = item.get("suggestedHumanReadableName") or item["exportedFileName"]
    name = re.sub(r"_\d+_[0-9A-Fa-f-]{36}", "", name)
    name = re.sub(r"[^A-Za-z0-9._-]", "_", name)
    # XCTest names the UI hierarchy of every failure alike: keep one per test.
    if name.startswith("App_UI_hierarchy"):
        test_name = re.sub(r"[^A-Za-z0-9_]", "", test.split("/")[-1])
        name = f"App_UI_hierarchy-{test_name or 'test'}.txt"
    base, ext = os.path.splitext(name)
    number = 1
    while os.path.exists(os.path.join(out, name)):
        number += 1
        name = f"{base}-{number}{ext}"
    shutil.copy(os.path.join(raw, item["exportedFileName"]), os.path.join(out, name))
    count += 1
print(f"exported {count} attachments")
PY
ls "$OUT"
