"""Prints the UDID of the named simulator on the newest iOS runtime.

usage: xcrun simctl list devices available -j | python3 scripts/simulator-udid.py "iPhone 17 Pro"
"""
import json
import re
import sys

name = sys.argv[1]
devices = json.load(sys.stdin)["devices"]


def version(runtime):
    # com.apple.CoreSimulator.SimRuntime.iOS-26-5 -> (26, 5)
    match = re.search(r"\.iOS-([\d-]+)$", runtime)
    return tuple(int(part) for part in match.group(1).split("-")) if match else ()


for runtime in sorted((r for r in devices if version(r)), key=version, reverse=True):
    for device in devices[runtime]:
        if device["name"] == name:
            print(device["udid"])
            sys.exit(0)
sys.exit(f"no available simulator named {name}")
