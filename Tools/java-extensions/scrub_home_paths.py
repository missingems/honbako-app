import os
import sys


def neutral(home: bytes) -> bytes:
    base = b"/build"
    if len(home) <= len(base):
        return b"/" * len(home)
    return base + b"_" * (len(home) - len(base))


def main() -> int:
    if len(sys.argv) not in (2, 3):
        print("usage: scrub_home_paths.py <archive> [<home>]", file=sys.stderr)
        return 2
    path = sys.argv[1]
    home = (sys.argv[2] if len(sys.argv) == 3 else os.path.expanduser("~")).rstrip("/").encode()
    if len(home) < 2:
        print("Refusing to rewrite an empty home folder", file=sys.stderr)
        return 2
    data = open(path, "rb").read()
    count = data.count(home + b"/")
    if count:
        replaced = data.replace(home + b"/", neutral(home) + b"/")
        assert len(replaced) == len(data)
        tmp = path + ".scrub"
        with open(tmp, "wb") as f:
            f.write(replaced)
        os.replace(tmp, path)
    print(f"{os.path.basename(path)}: {count} home-folder paths rewritten")
    return 0


if __name__ == "__main__":
    sys.exit(main())
