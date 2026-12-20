#!/usr/bin/env python3
"""Adds a release to source.json, the SideStore source of this app.

Values come from environment variables so that nothing from the workflow is pasted into code:
IPA_PATH, VERSION, BUILD, DOWNLOAD_URL, NOTES (optional), SOURCE_JSON (optional).
"""
import hashlib
import json
import os
import re
from datetime import datetime, timezone

MAX_VERSIONS = 10


def main() -> None:
    path = os.environ.get("SOURCE_JSON", "source.json")
    ipa_path = os.environ["IPA_PATH"]
    version = os.environ["VERSION"]
    build = os.environ["BUILD"]
    download_url = os.environ["DOWNLOAD_URL"]
    notes = os.environ.get("NOTES", "").strip() or f"Library {version}"

    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise SystemExit(f"invalid version: {version}")
    if not re.fullmatch(r"\d+", build):
        raise SystemExit(f"invalid build number: {build}")
    if not download_url.startswith("https://github.com/"):
        raise SystemExit(f"unexpected download URL: {download_url}")

    with open(ipa_path, "rb") as f:
        data = f.read()

    entry = {
        "version": version,
        "buildVersion": build,
        "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "localizedDescription": notes,
        "downloadURL": download_url,
        "size": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
        "minOSVersion": "26.0",
    }

    with open(path, encoding="utf-8") as f:
        source = json.load(f)
    app = source["apps"][0]
    others = [v for v in app.get("versions", []) if v.get("version") != version]
    app["versions"] = ([entry] + others)[:MAX_VERSIONS]

    with open(path, "w", encoding="utf-8") as f:
        json.dump(source, f, ensure_ascii=False, indent=2)
        f.write("\n")
    print(f"source.json: added {version} (build {build}, {len(data)} bytes)")


if __name__ == "__main__":
    main()
