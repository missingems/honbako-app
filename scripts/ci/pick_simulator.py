#!/usr/bin/env python3
import json, re, sys


def pick(devices, newest=None):
    limit = tuple(int(n) for n in newest.split(".")) if newest else None
    choices = []
    for runtime, found in devices.items():
        match = re.search(r"\.iOS-(\d+)-(\d+)", runtime)
        if not match:
            continue
        version = (int(match.group(1)), int(match.group(2)))
        if limit and version > limit[:2]:
            continue
        for device in found:
            name = device["name"]
            if device.get("isAvailable", True) and name.startswith("iPhone") and "Duo" not in name:
                choices.append((version, bool(re.fullmatch(r"iPhone \d+ Pro", name)), name, device["udid"]))
    return max(choices) if choices else None


if __name__ == "__main__":
    choice = pick(json.load(sys.stdin)["devices"], sys.argv[1] if len(sys.argv) > 1 else None)
    if not choice:
        sys.exit("No iPhone simulator found.")
    print(f"Testing on {choice[2]}, iOS {choice[0][0]}.{choice[0][1]}", file=sys.stderr)
    print(choice[3])
