#!/usr/bin/env python3
import json, os, re, subprocess, sys, tempfile

BINARY = (".a", ".aar", ".dex", ".dylib", ".framework", ".jar", ".o", ".otf", ".so", ".ttc", ".ttf",
          ".wasm", ".whl", ".woff", ".woff2", ".xcframework", ".zip")


def files(root):
    if os.path.exists(os.path.join(root, ".git")):
        out = subprocess.run(["git", "-C", root, "ls-files", "-z"], check=True, capture_output=True).stdout
        return sorted(p for p in out.decode().split("\0") if p and os.path.exists(os.path.join(root, p)))
    found = []
    for folder, _, names in os.walk(root):
        found += [os.path.relpath(os.path.join(folder, n), root) for n in names]
    return sorted(found)


def read(root, path):
    try:
        with open(os.path.join(root, path), encoding="utf-8") as f:
            return f.read()
    except (FileNotFoundError, UnicodeDecodeError):
        return ""


def check(root):
    problems, warnings = [], []
    listed = json.loads(read(root, "scripts/checks/licences.json") or "{}")
    compatible = set(listed.get("compatible", []))
    notice, permission = read(root, "NOTICE"), read(root, "ADDITIONAL-PERMISSION.md")
    paths = files(root)

    def judge(kind, name, version, where):
        entry = listed.get(kind, {}).get(name)
        if not entry:
            problems.append(f"{where}: {name} has no licence listed in scripts/checks/licences.json")
            return
        parts = re.split(r" AND ", entry.get("licence", ""))
        if not all(part in compatible for part in parts):
            wanted = entry.get("permission")
            if not wanted or wanted not in permission:
                problems.append(f"{where}: {name} is {entry.get('licence') or 'unlicensed'}, which is not on the "
                                "compatible list, and ADDITIONAL-PERMISSION.md doesn't name it")
        if entry.get("notice", name) not in notice:
            problems.append(f"{where}: {name} is not in NOTICE")
        if version and entry.get("version") != version:
            warnings.append(f"{where}: {name} is now {version}, its licence was read at {entry.get('version')}")

    seen, resolved = set(), 0
    for path in paths:
        name = os.path.basename(path)
        if name == "Package.resolved":
            resolved += 1
            data = json.loads(read(root, path))
            for pin in data.get("pins", data.get("object", {}).get("pins", [])):
                identity = pin.get("identity") or pin.get("package", "").lower()
                state = pin["state"]
                seen.add(identity)
                judge("swift", identity, state.get("version") or state.get("revision"), path)
        elif name == "Package.swift" or name == "project.pbxproj":
            for url in re.findall(r'(?:url:\s*|repositoryURL = )"([^"]+)"', read(root, path)):
                identity = re.sub(r"\.git$", "", url.rstrip("/").split("/")[-1]).lower()
                seen.add(identity)
                judge("swift", identity, None, path)
        elif name == "package-lock.json":
            for key, package in json.loads(read(root, path)).get("packages", {}).items():
                if key:
                    judge("npm", key.split("node_modules/")[-1], package.get("version"), path)
        elif path.lower().endswith(BINARY) or ".xcframework/" in path or ".framework/" in path:
            judge("files", path, None, path)
    if any(p.endswith("project.pbxproj") for p in paths) and not resolved:
        problems.append("no Package.resolved found, so the pinned packages can't be checked")
    for wanted in ("LICENSE", "NOTICE", "ADDITIONAL-PERMISSION.md", "THIRD-PARTY-LICENSES.txt"):
        if not read(root, wanted):
            problems.append(f"{wanted} is missing")
    if "GNU GENERAL PUBLIC LICENSE" not in read(root, "LICENSE"):
        problems.append("LICENSE is not the GPL")
    for name in sorted(set(listed.get("swift", {})) - seen):
        warnings.append(f"{name} is listed but no longer used: remove it from licences.json and NOTICE")
    return sorted(set(problems)), sorted(set(warnings))


def self_test():
    here = os.path.dirname(os.path.abspath(__file__))
    root = os.path.dirname(os.path.dirname(here))
    with tempfile.TemporaryDirectory() as folder:
        for path in ("LICENSE", "NOTICE", "ADDITIONAL-PERMISSION.md", "THIRD-PARTY-LICENSES.txt",
                     "scripts/checks/licences.json"):
            target = os.path.join(folder, path)
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with open(target, "w", encoding="utf-8") as f:
                f.write(read(root, path))
        def pins(*names):
            with open(os.path.join(folder, "Package.resolved"), "w") as f:
                json.dump({"pins": [{"identity": n, "state": {"version": "1"}} for n in names]}, f)
        pins("nuke")
        assert not check(folder)[0], check(folder)[0]
        assert any("nuke is now 1" in w for w in check(folder)[1])
        pins("nuke", "unheard-of")
        assert any("unheard-of has no licence" in p for p in check(folder)[0])
        pins("nuke")
        open(os.path.join(folder, "mystery.jar"), "w").close()
        assert any("mystery.jar has no licence" in p for p in check(folder)[0])
        os.remove(os.path.join(folder, "mystery.jar"))
        os.remove(os.path.join(folder, "ADDITIONAL-PERMISSION.md"))
        pins("swift-package-manager-google-mobile-ads")
        assert any("not on the compatible list" in p for p in check(folder)[0])
    print("Licence check self-test passed.")


if __name__ == "__main__":
    if "--self-test" in sys.argv:
        self_test()
        sys.exit()
    problems, warnings = check(os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "."))
    for line in warnings:
        print("warning:", line)
    for line in problems:
        print("error:", line)
    print(f"Licence check: {len(problems)} problem(s), {len(warnings)} warning(s).")
    sys.exit(bool(problems))
