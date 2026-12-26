#!/usr/bin/env python3
import hashlib, json, math, os, re, sys, tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from check_licences import files

ALLOWED = "scripts/checks/allowed-findings.json"

PRIVATE_FILES = re.compile(r"""(?ix)
    (^|/)(\.env(\..+)?|\.netrc|\.npmrc|id_(rsa|dsa|ecdsa|ed25519)|credentials\.json|LocalSigning\.xcconfig|LocalAccounts\.xcconfig
        |LocalJavaExtensions\.xcconfig|\.DS_Store|\.dev\.vars)$
    |\.(p8|p12|pfx|pem|key|cer|mobileprovision|provisionprofile|keychain(-db)?|keystore|jks|sqlite|ipa|dSYM\.zip)$
    |\.private\.|(^|/)private-owner|\.(xcresult|xcarchive|trace)(/|$)
    |(^|/)(node_modules|\.claude|\.codex|DerivedData|xcuserdata|reviewer-fixtures|\.wrangler)/
    |^AppStore/(?!permission-strings/)|(^|/)wrangler[^/]*\.(jsonc?|toml)$""")

RULES = {
    "private key": re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----\s*[A-Za-z0-9+/=\s]{40,}"),
    "service token": re.compile(
        r"\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|xox[abprs]-[A-Za-z0-9-]{10,}"
        r"|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|sk-[A-Za-z0-9_-]{20,}|sk_(?:live|test)_[A-Za-z0-9]{16,}"
        r"|glpat-[A-Za-z0-9_-]{20}|npm_[A-Za-z0-9]{36}|atk_[A-Za-z0-9]{20,}|(?:appl|goog)_[A-Za-z0-9]{20,})\b"),
    "signed web token": re.compile(r"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"),
    "developer team": re.compile(r"\bDEVELOPMENT_TEAM\s*=\s*\"?[A-Z0-9]{10}\b"),
    "advertising account": re.compile(r"\bca-app-pub-\d{16}\b"),
    "password in an address": re.compile(r"\bhttps?://[^/\s:@\"'<>()\\]{3,}:[^/\s:@\"'<>()\\]{6,}@[^\s\"'<>]+"),
    "home folder": re.compile(r"/(?:Users|home)/(?!runner/|Shared/|you/|name/|me/|example/)[A-Za-z][\w.-]*/"),
}
ASSIGNED = re.compile(r"""(?i)[\w-]*(?:password|passwd|secret|token|api_?key|bearer|authorization)[\w-]*
    ["']?\s*(?::\s*\w+\s*)?[:=]\s*["']?(?:Bearer\ |Basic\ )?([A-Za-z0-9+/_=.-]{20,})""", re.X)
EMAIL = re.compile(r"[\w.+-]+@([A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,})\b")
HOST = re.compile(r"\b(?:[a-z0-9-]+\.)+(?:workers\.dev|pages\.dev|ngrok(?:-free)?\.app|ts\.net|trycloudflare\.com"
                  r"|fly\.dev|onrender\.com|herokuapp\.com|railway\.app|vercel\.app|netlify\.app|amazonaws\.com)\b", re.I)
ADDRESS = re.compile(r"(?<![\d.])(\d{1,3}(?:\.\d{1,3}){3})(?![\d.])")

EXAMPLE_DOMAIN = re.compile(r"(?i)(^|\.)(example(\.(com|org|net|invalid|test))?|invalid|test|localhost|local)$")
PUBLIC_EMAILS = {"jun@honbako.xyz", "noreply@github.com"}
RESERVED = re.compile(r"^(0|10|127|224|239|255)\.|^169\.254\.|^172\.(1[6-9]|2\d|3[01])\.|^192\.(168|0)\.|^198\.(18|19|51)\."
                      r"|^203\.0\.113\.|^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.")


def entropy(text):
    return -sum(text.count(c) / len(text) * math.log2(text.count(c) / len(text)) for c in set(text))


def findings(path, text):
    for rule, pattern in RULES.items():
        for match in pattern.finditer(text):
            if rule == "password in an address":
                host = re.split(r"[/:?#\\]", match.group(0).rsplit("@", 1)[1])[0]
                if EXAMPLE_DOMAIN.search(host):
                    continue
            yield rule, match.group(0), match.start()
    for match in ASSIGNED.finditer(text):
        value = match.group(1)
        if re.search(r"\d", value) and re.search(r"[A-Za-z]", value) and entropy(value) >= 3.5:
            yield "secret value", value, match.start(1)
    for match in EMAIL.finditer(text):
        address = match.group(0).lower()
        if address not in PUBLIC_EMAILS and not EXAMPLE_DOMAIN.search(match.group(1)):
            yield "email address", address, match.start()
    for match in HOST.finditer(text):
        yield "private host", match.group(0).lower(), match.start()
    if not path.endswith((".pbxproj", ".svg", ".xcscheme")):
        for match in ADDRESS.finditer(text):
            parts = [int(p) for p in match.group(1).split(".")]
            if max(parts) <= 255 and not RESERVED.search(match.group(1)):
                yield "network address", match.group(1), match.start()


def fingerprint(value):
    return hashlib.sha256(value.encode()).hexdigest()


def check(root, fingerprints=False):
    try:
        with open(os.path.join(root, ALLOWED), encoding="utf-8") as f:
            allowed = {(a["path"], a["rule"], a["sha256"]): False for a in json.load(f)["allowed"]}
    except FileNotFoundError:
        allowed = {}
    problems = []
    for path in files(root):
        if PRIVATE_FILES.search(path):
            problems.append(f"{path}: private file")
            continue
        with open(os.path.join(root, path), "rb") as f:
            data = f.read()
        try:
            text, binary = data.decode("utf-8"), False
        except UnicodeDecodeError:
            text, binary = data.decode("latin-1"), True
        for rule, value, at in findings(path, text):
            if binary and rule in ("network address", "secret value", "email address"):
                continue
            key = (path, rule, fingerprint(value))
            if key in allowed:
                allowed[key] = True
                continue
            line = text.count("\n", 0, at) + 1
            problems.append(f"{path}:{line}: {rule}" + (f" {key[2]}" if fingerprints else ""))
    stale = [f"{path}: allowed {rule} is no longer there" for (path, rule, _), used in allowed.items() if not used]
    return sorted(set(problems)), sorted(set(stale))


def self_test():
    planted = {
        "private key": "-----BEGIN " + "PRIVATE KEY-----\n" + "QUJD" * 20,
        "service token": "gh" + "p_" + "a1B2" * 9,
        "signed web token": "ey" + "JhbGciOiJI." + "abcdefghij." + "klmnopqrst",
        "advertising account": "ca-app-" + "pub-1234567890123456",
        "password in an address": "https://someone:" + "hunter22pass@" + "library.mailprovider.com",
        "home folder": "/Us" + "ers/somebody/Documents",
        "secret value": "api_key = \"" + "9fK2mQ7xZp4LtR8vWc3N\"",
        "email address": "somebody" + "@" + "mailprovider.com",
        "private host": "thing.account" + ".workers" + ".dev",
        "developer team": "DEVELOPMENT_TEAM = " + "AB12CD34EF;",
        "network address": "server 8.8" + ".4.4",
    }
    with tempfile.TemporaryDirectory() as folder:
        for rule, text in planted.items():
            with open(os.path.join(folder, "file.txt"), "w") as f:
                f.write(text)
            problems = check(folder)[0]
            assert any(rule in p for p in problems), f"missed: {rule}"
            assert not any(text in p for p in problems), f"printed: {rule}"
        with open(os.path.join(folder, "file.txt"), "w") as f:
            f.write("mail reader@example.com or https://user:password@books.example/ or jun@honbako.xyz, http://192.168.1.4, token = response.accessToken\n")
        assert not check(folder)[0], check(folder)[0]
        for name in ("AuthKey_ABC.p8", ".env", "notes.private.json", "LocalSigning.xcconfig"):
            open(os.path.join(folder, name), "w").close()
            assert check(folder)[0], f"missed file: {name}"
            os.remove(os.path.join(folder, name))
    print("Secret check self-test passed.")


if __name__ == "__main__":
    if "--self-test" in sys.argv:
        self_test()
        sys.exit()
    arguments = [a for a in sys.argv[1:] if not a.startswith("--")]
    problems, stale = check(os.path.abspath(arguments[0] if arguments else "."), "--fingerprints" in sys.argv)
    for line in stale:
        print("warning:", line)
    for line in problems:
        print("error:", line)
    print(f"Secret check: {len(problems)} problem(s), {len(stale)} warning(s).")
    sys.exit(bool(problems))
