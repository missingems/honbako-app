#!/usr/bin/env python3
import argparse, base64, json, os, subprocess, sys, time, urllib.error, urllib.parse, urllib.request

API = "https://api.appstoreconnect.apple.com/v1"


def encoded(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def raw_signature(der):
    if der[0] != 0x30:
        raise ValueError("not a signature")
    at, numbers = 2, []
    for _ in range(2):
        if der[at] != 0x02:
            raise ValueError("not a signature")
        length = der[at + 1]
        numbers.append(int.from_bytes(der[at + 2:at + 2 + length], "big").to_bytes(32, "big"))
        at += 2 + length
    return b"".join(numbers)


def token(key_id, issuer, key_path, now=None):
    now = int(now or time.time())
    header = encoded(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    claims = encoded(json.dumps({"iss": issuer, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"}).encode())
    signed = f"{header}.{claims}"
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_path], input=signed.encode(),
                         check=True, capture_output=True).stdout
    return f"{signed}.{encoded(raw_signature(der))}"


def call(method, path, query=None, body=None):
    url = f"{API}/{path}" + ("?" + urllib.parse.urlencode(query) if query else "")
    data = json.dumps(body).encode() if body else None
    for attempt in range(4):
        request = urllib.request.Request(url, data, method=method, headers={
            "Content-Type": "application/json",
            "Authorization": "Bearer " + token(os.environ["ASC_KEY_ID"], os.environ["ASC_ISSUER_ID"],
                                               os.environ["ASC_KEY_PATH"])})
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                text = response.read()
                return json.loads(text) if text else {}
        except urllib.error.HTTPError as error:
            if error.code in (429, 500, 502, 503, 504) and attempt < 3:
                time.sleep(15 * (attempt + 1))
                continue
            try:
                reasons = "; ".join(e.get("detail") or e.get("title", "") for e in json.load(error)["errors"])
            except Exception:
                reasons = "no reason given"
            sys.exit(f"App Store Connect refused {method} {path} ({error.code}): {reasons}")
        except urllib.error.URLError:
            if attempt == 3:
                raise
            time.sleep(15 * (attempt + 1))


def one(items, what):
    if len(items) != 1:
        sys.exit(f"Expected one {what}, found {len(items)}.")
    return items[0]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--bundle-id", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--group", required=True)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--minutes", type=int, default=60)
    options = parser.parse_args()

    apps = call("GET", "apps", {"filter[bundleId]": options.bundle_id})["data"]
    app = one([a for a in apps if a["attributes"]["bundleId"] == options.bundle_id], "app with that ID")["id"]
    groups = call("GET", "betaGroups", {"filter[app]": app, "limit": 200})["data"]
    group = one([g for g in groups if g["attributes"]["name"] == options.group], "tester group with that name")
    if not group["attributes"]["isInternalGroup"]:
        sys.exit("That group is for outside testers. This only gives builds to internal ones.")
    wanted = {"filter[app]": app, "filter[preReleaseVersion.version]": options.version,
              "filter[version]": options.build, "filter[preReleaseVersion.platform]": "IOS"}

    if options.check:
        if call("GET", "builds", wanted)["data"]:
            sys.exit(f"{options.version} ({options.build}) is already uploaded. Use a higher build number.")
        print("The key works, the tester group is there and the build number is free.")
        return

    end = time.time() + options.minutes * 60

    def wait(what, look):
        while True:
            found = look()
            if found:
                return found
            if time.time() > end:
                sys.exit(f"Gave up after {options.minutes} minutes waiting for {what}.")
            print(f"Waiting for {what}…", flush=True)
            time.sleep(30)

    def processed():
        builds = call("GET", "builds", wanted)["data"]
        if not builds:
            return None
        state = builds[0]["attributes"]["processingState"]
        if state in ("FAILED", "INVALID"):
            sys.exit(f"Apple couldn't use the build: {state}.")
        return builds[0]["id"] if state == "VALID" else None

    build = wait("Apple to process the build", processed)
    if not group["attributes"].get("hasAccessToAllBuilds"):
        call("POST", f"betaGroups/{group['id']}/relationships/builds",
             body={"data": [{"type": "builds", "id": build}]})

    def testing():
        state = call("GET", f"builds/{build}/buildBetaDetail")["data"]["attributes"]["internalBuildState"]
        if state in ("PROCESSING_EXCEPTION", "MISSING_EXPORT_COMPLIANCE", "EXPIRED"):
            sys.exit(f"Testers can't get the build: {state}.")
        return state == "IN_BETA_TESTING"

    wait("the build to reach testers", testing)
    print(f"{options.version} ({options.build}) is with {options.group}.")


if __name__ == "__main__":
    main()
