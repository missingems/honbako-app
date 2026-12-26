#!/usr/bin/env python3
import argparse, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TARGET = "HonbakoTests"
TYPE = re.compile(r"^(?:@\w+(?:\([^\n]*\))?\s+)*(?:(?:public|internal|private|fileprivate|final|nonisolated)\s+)*"
                  r"(?:struct|class|enum|actor)\s+(\w+)", re.M)
TEST = re.compile(r"@Test\b|^\s*(?:@\w+\s+)*func test\w+\(", re.M)
SKIPPED = os.path.join(ROOT, "scripts", "ci", "skipped-tests.txt")


def suites():
    found = {}
    folder = os.path.join(ROOT, TARGET)
    for name in sorted(os.listdir(folder)):
        if not name.endswith(".swift"):
            continue
        with open(os.path.join(folder, name), encoding="utf-8") as f:
            text = f.read()
        types = list(TYPE.finditer(text))
        for at, match in enumerate(types):
            body = text[match.end():types[at + 1].start() if at + 1 < len(types) else len(text)]
            count = len(TEST.findall(body))
            if count:
                found[match.group(1)] = found.get(match.group(1), 0) + count
    return found


def split(sizes, parts):
    loads, shares = [0] * parts, [[] for _ in range(parts)]
    for name, size in sorted(sizes.items(), key=lambda item: (-item[1], item[0])):
        part = loads.index(min(loads))
        loads[part] += size
        shares[part].append(name)
    return [sorted(s) for s in shares], loads


def skipped():
    with open(SKIPPED, encoding="utf-8") as f:
        return [l.split("#")[0].strip() for l in f if l.split("#")[0].strip()]


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--part", type=int)
    parser.add_argument("--of", type=int, required=True)
    parser.add_argument("--show", action="store_true")
    options = parser.parse_args()
    shares, loads = split(suites(), options.of)
    if options.show:
        for number, (share, load) in enumerate(zip(shares, loads), 1):
            print(f"Part {number}: {len(share)} suites, {load} tests")
        sys.exit()
    if not options.part or not 1 <= options.part <= options.of:
        parser.error("--part has to be between 1 and --of")
    if options.part < options.of:
        lines = [f"-only-testing:{TARGET}/{name}" for name in shares[options.part - 1]]
    else:
        lines = [f"-skip-testing:{TARGET}/{name}" for share in shares[:-1] for name in share]
    print("\n".join(lines + [f"-skip-testing:{TARGET}/{name}" for name in skipped()]))
