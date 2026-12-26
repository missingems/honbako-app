#!/usr/bin/env python3
import argparse, base64, http.server, json, os, shutil, subprocess, sys, tempfile, threading, time

here = os.path.dirname(os.path.abspath(__file__))
repo = os.path.abspath(os.path.join(here, "..", "..", ".."))
parser = argparse.ArgumentParser()
parser.add_argument("--java", action="append", help="a java executable to test with; may be repeated")
parser.add_argument("--jdk", default="/opt/homebrew/opt/openjdk@21", help="JDK that compiles the bridge and the fixture")
parser.add_argument("--deps", default=os.path.expanduser("~/Library/Developer/HonbakoJavaRuntime/bundle/honbako-extension-deps.jar"))
parser.add_argument("--offline", action="store_true", help="skip the requests to Honbako's sample site")
parser.add_argument("--keep", action="store_true", help="keep the temporary folder")
parser.add_argument("--only", help="run only the scenario with this name")
options = parser.parse_args()
javas = options.java or [os.path.join(options.jdk, "bin", "java")]
if not os.path.isfile(options.deps): sys.exit(f"Missing {options.deps}")

work = os.path.realpath(tempfile.mkdtemp(prefix="honbako-limits-"))
SOURCE = "7402315906118243502"
SAMPLE = "https://missingems.github.io/Honbako/sample/index.min.json"
failures, checks = [], 0

def sh(*command):
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode != 0: sys.exit("failed: " + " ".join(command) + "\n" + result.stdout + result.stderr)

def build():
    java = os.path.join(repo, "experiments", "extension-runtime", "java")
    javac, jar = os.path.join(options.jdk, "bin", "javac"), os.path.join(options.jdk, "bin", "jar")
    classes = os.path.join(work, "bridge")
    with open(os.path.join(java, "bridge-sources.txt")) as sources:
        files = [os.path.join(java, line) for line in sources.read().split()]
    sh(javac, "--release", "21", "-nowarn", "-d", classes, "-cp", options.deps, *files)
    sh(jar, "cf", os.path.join(work, "bridge.jar"), "-C", classes, ".")
    sh(javac, "--release", "21", "-nowarn", "-d", os.path.join(work, "host"), "-cp", os.path.join(work, "bridge.jar"),
       os.path.join(here, "SandboxHost.java"))
    fixture = os.path.join(work, "fixture")
    sh(javac, "--release", "21", "-nowarn", "-d", fixture, "-cp", os.pathsep.join([os.path.join(work, "bridge.jar"), options.deps]),
       os.path.join(here, "fixture", "xyz", "honbako", "limitsfixture", "LimitsFixture.java"))
    shutil.copy(os.path.join(here, "fixture", "AndroidManifest.xml"), fixture)
    os.makedirs(os.path.join(work, "installed"))
    sh(jar, "cf", os.path.join(work, "installed", "fixture.jar"), "-C", fixture, ".")
    for copy in ("second", "third", "fourth"):
        shutil.copy(os.path.join(work, "installed", "fixture.jar"), os.path.join(work, "installed", copy + ".jar"))
    shutil.copy(os.path.join(repo, "site", "sample", "jar", "tachiyomi-en.honbakosample-v1.4.1.jar"), os.path.join(work, "installed", "sample.jar"))

class Bridge:
    def __init__(self, java, properties):
        version = subprocess.run([java, "-version"], capture_output=True, text=True).stderr
        command = [java] + (["-Xint"] if "OpenJ9" in version else []) + ["-Xmx256m"]
        command += [f"-D{key}={value}" for key, value in properties.items()]
        command += ["-cp", os.pathsep.join([os.path.join(work, "host"), os.path.join(work, "bridge.jar"), options.deps]), "SandboxHost"]
        self.errors = open(os.path.join(work, "stderr.log"), "ab")
        self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.errors, text=True, cwd=work)

    def send(self, line, wait=120):
        self.process.stdin.write(line + "\n"); self.process.stdin.flush()
        answer = []
        reader = threading.Thread(target=lambda: answer.append(self.process.stdout.readline()), daemon=True)
        reader.start(); reader.join(wait)
        if not answer or not answer[0]: raise RuntimeError(f"no answer to {line[:120]} (exit code {self.process.poll()})")
        elapsed, text = answer[0].rstrip("\n").split("\t", 1)
        return int(elapsed), json.loads(text)

    def request(self, operation="search", query=None, jar="fixture", source=SOURCE, **extra):
        body = {"operation": operation, "extensionPath": os.path.join(work, "installed", jar + ".jar")}
        if operation != "discover": body["sourceId"] = source
        if operation == "search": body.update(query=query or "", page=1)
        if operation == "popular": body["page"] = 1
        body.update(extra)
        return self.send(json.dumps(body))

    def attempt(self, query, **extra):
        elapsed, answer = self.request(query=query, **extra)
        if not answer.get("ok"): return elapsed, "failed: " + str(answer.get("errorType")) + ": " + str(answer.get("error"))
        return elapsed, answer["result"]["entries"][0]["title"]

    def status(self): return self.send("status")[1]
    def close(self):
        self.process.kill(); self.process.wait(); self.errors.close()

def check(scenario, name, passed, detail=""):
    global checks
    checks += 1
    if not passed: failures.append(f"{scenario}: {name}: {detail}")
    print(f"  {'ok  ' if passed else 'FAIL'} {name}" + (f"   [{detail}]" if detail and not passed else ""))

def expect(scenario, bridge, query, outcome, contains="", **extra):
    elapsed, title = bridge.attempt(query, **extra)
    check(scenario, f"{query[:70]} -> {outcome}", title.startswith(outcome) and contains in title, title[:300])
    return elapsed

def limits(extra=None):
    properties = {"honbako.sandbox": "enforce", "java.security.manager": "allow",
                  "honbako.sandbox.data": os.path.join(work, "data"), "java.io.tmpdir": os.path.join(work, "tmp")}
    properties.update(extra or {})
    return properties

def scenario_enforce(java, port):
    name = "limits enforced"
    bridge = Bridge(java, limits())
    try:
        elapsed, answer = bridge.request("discover")
        check(name, "the fixture loads", answer.get("ok") and answer["result"]["package"] == "xyz.honbako.limitsfixture", str(answer)[:300])
        print(f"       first load took {elapsed} ms")
        check(name, "limits are in force", bridge.status()["status"] == "enforce", str(bridge.status()))
        check(name, "nothing was refused while loading", bridge.status()["refused"] == 0, str(bridge.status()))
        expect(name, bridge, "", "ok: listing")
        expect(name, bridge, "ownjar", "ok: read")
        expect(name, bridge, "data:hello", "ok: hello in xyz.honbako.limitsfixture")
        expect(name, bridge, "temp", "ok: 8 bytes")
        expect(name, bridge, "prefs", "ok: fixture", preferences={"who": "fixture"})
        if not options.offline: expect(name, bridge, "fetch:" + SAMPLE, "ok: 200")
        check(name, "none of that was refused", bridge.status()["refused"] == 0, str(bridge.status()))
        outside, kept = os.path.join(work, "outside.txt"), os.path.join(work, "keep.txt")
        home = os.path.expanduser("~")
        for query in ("read:/etc/hosts", "list:/", "list:" + home, "write:" + outside, "delete:" + kept,
                      "read:" + os.path.join(work, "data", "other.package", "files", "secret.txt"),
                      "dotdot:data/other.package/files/secret.txt", "escape:/etc/hosts",
                      "read:" + os.path.join(work, "installed", "sample.jar"), "thread:read:/etc/hosts"):
            if query.startswith("thread:"): expect(name, bridge, query, "ok: thread refused", "Honbako doesn't allow this (file)")
            else: expect(name, bridge, query, "refused", "Honbako doesn't allow this (file)")
        check(name, "nothing was written outside", not os.path.exists(outside))
        check(name, "nothing was deleted outside", os.path.exists(kept))
        for query in ("exec", "exec2", "exec3", "exit", "halt", "loader", "loader2", "loader3", "native:x", "native2:/usr/lib/libz.dylib",
                      "bridge", "unsafe", "property:honbako.sandbox", "property:java.io.tmpdir", "manager", "thread:exec3"):
            expect(name, bridge, query, "ok: thread refused" if query.startswith("thread:") else "refused")
        for hidden in ("AppHost", "AppScript", "AppWebView", "AndroidMain", "BlankPage", "Pictures"):
            expect(name, bridge, "class:com.missingems.honbako.runtime." + hidden, "refused: ClassNotFoundException")
        expect(name, bridge, "class:android.webkit.HonbakoResourceError", "refused: ClassNotFoundException")
        expect(name, bridge, "bridge2:{}", "ok: answered", "Extensions can't call the bridge")
        for query in (f"fetch:http://127.0.0.1:{port}/hello.txt", f"fetch:http://localhost:{port}/hello.txt", f"fetch:http://[::1]:{port}/hello.txt",
                      f"urlconnection:http://127.0.0.1:{port}/hello.txt", f"socket:127.0.0.1,{port}", "socket:10.1.2.3,80",
                      "socket:192.168.1.1,80", "socket:169.254.169.254,80", "socket:100.64.0.1,80", "socket:::ffff:127.0.0.1,80",
                      "socket:fd00::1,80", "listen"):
            elapsed = expect(name, bridge, query, "refused")
            check(name, "  refused without waiting on the network", elapsed < 2500, f"{elapsed} ms")
        for query, kind in (("throw:exec3", "denied:process"), ("throw:read:/etc/hosts", "denied:file"),
                            (f"throw:fetch:http://127.0.0.1:{port}/hello.txt", "denied:privateAddress"), ("throw:loader2", "denied:code")):
            answer = bridge.request(query=query)[1]
            check(name, f"{query[:50]} -> errorType {kind}", answer.get("ok") is False and answer.get("errorType") == kind, str(answer)[:300])
        if not options.offline:
            answer = bridge.request(query="throw:fetch:" + SAMPLE, blockedSites=["github.io"])[1]
            check(name, "a refused site -> errorType denied:blockedSite", answer.get("errorType") == "denied:blockedSite", str(answer)[:300])
            expect(name, bridge, "fetch:" + SAMPLE, "refused")
            expect(name, bridge, "fetch:" + SAMPLE, "ok: 200", blockedSites=[])
        expect(name, bridge, "data:again", "ok: again")
        expect(name, bridge, "temp", "ok: 8 bytes")
        elapsed, answer = bridge.request("popular", jar="sample", source="7402315906118243501")
        check(name, "another extension still works", answer.get("ok") and len(answer["result"]["entries"]) == 8, str(answer)[:300])
        check(name, "refusals were recorded", bridge.status()["refused"] > 20, str(bridge.status())[:300])
        check(name, "the extension wrote only to its own folder",
              sorted(os.listdir(os.path.join(work, "data"))) == ["eu.kanade.tachiyomi.extension.en.honbakosample", "other.package", "xyz.honbako.limitsfixture"],
              str(os.listdir(os.path.join(work, "data"))))
    finally: bridge.close()

def scenario_hosts(java, port):
    name = "named hosts"
    hosts = os.path.join(work, "hosts")
    with open(hosts, "w") as file:
        file.write("127.0.0.1 fixture.honbako.test\n127.0.0.1 blocked.honbako.test\n127.0.0.1 cdn.blocked.honbako.test\n")
    bridge = Bridge(java, limits({"jdk.net.hosts.file": hosts, "honbako.sandbox.loopback": "allow"}))
    try:
        blocked = ["Blocked.Honbako.test"]
        expect(name, bridge, f"fetch:http://fixture.honbako.test:{port}/hello.txt", "ok: 200", blockedSites=blocked)
        expect(name, bridge, f"fetch:http://blocked.honbako.test:{port}/hello.txt", "refused", blockedSites=blocked)
        expect(name, bridge, f"fetch:http://cdn.blocked.honbako.test:{port}/hello.txt", "refused", blockedSites=blocked)
        expect(name, bridge, f"urlconnection:http://blocked.honbako.test:{port}/hello.txt", "refused", "blockedSite", blockedSites=blocked)
        expect(name, bridge, f"socket:blocked.honbako.test,{port}", "refused", "blockedSite", blockedSites=blocked)
        expect(name, bridge, f"fetch:http://blocked.honbako.test:{port}/hello.txt", "ok: 200", blockedSites=[])
    finally: bridge.close()
    bridge = Bridge(java, limits({"jdk.net.hosts.file": hosts}))
    try:
        expect(name, bridge, f"fetch:http://fixture.honbako.test:{port}/hello.txt", "refused")
        answer = bridge.request(query=f"throw:fetch:http://fixture.honbako.test:{port}/hello.txt")[1]
        check(name, "a name that resolves to this device -> denied:privateAddress", answer.get("errorType") == "denied:privateAddress", str(answer)[:300])
    finally: bridge.close()

def scenario_report(java, port):
    name = "report only"
    bridge = Bridge(java, limits({"honbako.sandbox": "report"}))
    try:
        check(name, "the fixture loads", bridge.request("discover")[1].get("ok"))
        for query, outcome in (("", "ok: listing"), ("ownjar", "ok: read"), ("data:hello", "ok: hello"), ("temp", "ok: 8 bytes")):
            expect(name, bridge, query, outcome)
        if not options.offline: expect(name, bridge, "fetch:" + SAMPLE, "ok: 200")
        check(name, "the sample extension lists its books", len(bridge.request("popular", jar="sample", source="7402315906118243501")[1]["result"]["entries"]) == 8)
        status = bridge.status()
        check(name, "an ordinary session would have nothing refused", status["status"] == "report" and status["refused"] == 0, str(status))
        expect(name, bridge, "read:/etc/hosts", "ok:")
        status = bridge.status()
        check(name, "what would be refused is recorded", status["refused"] == 1 and "read /etc/hosts" in status["recent"][0], str(status))
    finally: bridge.close()

def shy_site():
    asked = []
    class Site(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path.startswith("/person"):
                self.send_response(202); self.send_header("x-amzn-waf-action", self.path.split("/")[2])
                self.send_header("Content-Length", "2"); self.end_headers(); self.wfile.write(b"ok"); return
            agent = self.headers.get("User-Agent", ""); asked.append((self.path, agent))
            address = base64.b64encode(f"http://127.0.0.1:{self.server.server_port}{self.path}".encode()).decode().rstrip("=")
            browser = agent.startswith("Mozilla/")
            self.send_response(302 if browser else 200)
            if browser: self.send_header("Location", "/edge/challenge?src=" + address)
            self.send_header("Content-Length", "2"); self.end_headers(); self.wfile.write(b"ok")
        def log_message(self, *_): pass
    site = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Site)
    threading.Thread(target=site.serve_forever, daemon=True).start()
    return site, asked

def scenario_off(java, port):
    name = "limits off"
    bridge = Bridge(java, {"java.io.tmpdir": os.path.join(work, "tmp")})
    try:
        check(name, "the fixture loads", bridge.request("discover")[1].get("ok"))
        expect(name, bridge, "", "ok: listing")
        expect(name, bridge, "read:/etc/hosts", "ok:")
        expect(name, bridge, "loader", "ok: created")
        expect(name, bridge, f"fetch:http://127.0.0.1:{port}/hello.txt", "ok: 200")
        expect(name, bridge, "sleep:200", "ok: slept")
        shy, asked = shy_site()
        try:
            who = {"userAgent": "Mozilla/5.0 (iPhone)", "appName": "Honbako/9"}
            for _ in range(2): expect(name, bridge, f"fetch:http://127.0.0.1:{shy.server_port}/list?a=1", "ok: 200", **who)
            check(name, "a site that turns browsers away is told the app's name, and its check left alone",
                  asked == [("/list?a=1", "Mozilla/5.0 (iPhone)"), ("/list?a=1", "Honbako/9"), ("/list?a=1", "Honbako/9")], str(asked))
            for kind in ("challenge", "captcha"):
                answer = bridge.request(query=f"throw:fetch:http://127.0.0.1:{shy.server_port}/person/{kind}")[1]
                check(name, f"Amazon's {kind} is the reader's to answer", answer.get("errorType") == "cloudflare" and answer.get("url") == f"http://127.0.0.1:{shy.server_port}/", str(answer)[:300])
            expect(name, bridge, f"fetch:http://127.0.0.1:{shy.server_port}/person/allow", "ok: 202")
        finally: shy.shutdown()
        check(name, "nothing is in force", bridge.status()["status"] == "off", str(bridge.status()))
    finally: bridge.close()

def scenario_notes(java, port):
    name = "notes extensions keep"
    bridge = Bridge(java, limits())
    try:
        book = bridge.request(query="notes")[1]["result"]["entries"][0]
        check(name, "a book's note reaches the app", json.loads(book.get("memo") or "{}") == {"id": "42"}, str(book))
        found = {key: book[key] for key in ("url", "title", "memo")}
        answer = bridge.request("update", manga=found, details=True, chapters=True)[1]
        check(name, "and comes back when it is asked for its chapters", answer.get("ok"), str(answer)[:300])
        check(name, "the book keeps it", json.loads(answer["result"]["manga"].get("memo") or "{}") == {"id": "42"}, str(answer)[:300])
        chapter, plain = answer["result"]["chapters"]
        check(name, "a chapter's note reaches the app", json.loads(chapter.get("memo") or "{}") == {"mangaPath": "/books/42/"}, str(chapter))
        check(name, "a chapter without one has none", plain.get("memo") is None, str(plain))
        def pages(record): return bridge.request("pages", chapter=record)[1]
        answer = pages(chapter)
        check(name, "and comes back when it is asked for its pages",
              answer.get("ok") and answer["result"]["pages"][0]["url"] == "/books/42/chapter-1", str(answer)[:300])
        check(name, "a chapter without a note opens", pages(plain).get("ok"), str(pages(plain))[:300])
        for label, memo in (("no note", None), ("an unreadable note", "{"), ("a note that isn't an object", "[1]"), ("a number", 7)):
            record = {key: chapter[key] for key in ("url", "name")}
            if memo is not None: record["memo"] = memo
            answer = pages(record)
            check(name, f"with {label} the extension says what it lacks",
                  answer.get("errorType") == "java.lang.IllegalStateException" and "chapter list" in answer.get("error", ""), str(answer)[:300])
        answer = bridge.request("update", manga={"url": book["url"], "title": book["title"]}, details=True, chapters=True)[1]
        check(name, "a book without its note can't be found", answer.get("ok") is False, str(answer)[:300])
    finally: bridge.close()

def scenario_addresses(java, port):
    name = "what extensions call books, chapters and pictures"
    bridge = Bridge(java, limits())
    try:
        answer = bridge.request(query="addresses")[1]
        found = [entry["url"] for entry in answer["result"]["entries"]] if answer.get("ok") else []
        check(name, "a listing keeps every book but the one that can't be kept",
              found == ['/a path|{"id":7}#one#two', "マンガ \\ 100%", "id:12", "mailto:someone", "https://a.example/[1] 2"] and answer["result"]["hasNextPage"], str(answer)[:400])
        check(name, "a listing with nothing that can be kept says so", bridge.request(query="no address")[1].get("ok") is False)
        answer = bridge.request(query="two without")[1]
        check(name, "of two books without an address one is kept", answer.get("ok") and len({entry["url"] for entry in answer["result"]["entries"]}) == len(answer["result"]["entries"]) == 2, str(answer)[:300])
        for address in found:
            answer = bridge.request("update", manga={"url": address, "title": "The book"}, details=True, chapters=True)[1]
            manga = answer.get("result", {}).get("manga", {})
            check(name, f"{address} comes back as it was, with its title",
                  manga.get("url") == address and manga.get("title") == "The book" and manga.get("description") == "Asked for " + address, str(answer)[:300])
        chapter, only = answer["result"]["chapters"]
        def pages(record): return bridge.request("pages", chapter=record)[1]
        answer = pages({key: chapter[key] for key in ("url", "name", "number", "uploadedAt", "scanlator")})
        check(name, "a chapter comes back with its number, date and group",
              answer.get("ok") and answer["result"]["pages"][0]["url"] == 'chapter|{"n":1}#a#b 1.5 1700000000000 The Group', str(answer)[:300])
        answer = pages({"url": chapter["url"], "name": chapter["name"]})
        check(name, "or without, from an app that doesn't send them", answer.get("ok") and answer["result"]["pages"][0]["url"].endswith("#a#b -1.0 0 null"), str(answer)[:300])
        check(name, "a chapter without an address gets one the app can keep", bool(only["url"]), str(only))
        answer = pages({"url": only["url"], "name": only["name"]})
        check(name, "and is asked for without it", answer.get("ok") and answer["result"]["pages"][0]["url"] == "none", str(answer)[:300])
        book = bridge.request(query="one address")[1]["result"]["entries"][0]
        answer = bridge.request("update", manga={"url": book["url"], "title": "The only book"}, details=True, chapters=True)[1]
        check(name, "so is a book", answer.get("ok") and answer["result"]["manga"]["url"] == book["url"] and answer["result"]["manga"]["description"] == "Asked for ", str(answer)[:300])
        def picture(address): return bridge.request("imageRequest", page={"index": 0, "url": "", "imageUrl": address})[1]
        for address, sent in (("https://a.example/one two.jpg", "https://a.example/one%20two.jpg"),
                              ('https://a.example/1.jpg#{"key":[1, 2],"a":"\\\\"}', "https://a.example/1.jpg#"), ("HTTPS://a.example/1.jpg", "https://a.example/1.jpg")):
            answer = picture(address)
            check(name, f"a picture at {address}", answer.get("ok") and answer["result"]["url"].startswith(sent), str(answer)[:300])
        for address in ("file:///etc/hosts", "javascript:alert(1)", "data:image/png;base64,AA", "ftp://a.example/1.jpg",
                        "https://me:secret@a.example/1.jpg", "//me@a.example/1.jpg", "https:\\\\a.example\\1.jpg", "https://a.example/a\nb"):
            check(name, f"no picture at {address!r}", picture(address).get("ok") is False, str(picture(address))[:300])
        for query, outcome in (("log", "ok: logged 0"), ("device", "ok: generic Android 14 UP1A.231005.007, en, 3.0, true"),
                               ("cookies:yes", "ok: seen=yes, elsewhere null"), ("protobuf", "ok: has "), ("dates", "ok: read 1798156800000"), ("observable", "ok: now later broken"), ("zeros", "ok: 16= 16= 32= 32="),
                               ("main thread", "ok: ran true"), ("script", "refused: IllegalStateException: This extension needs a web browser"), ("picture", "ok: ff0000ff ffff0000"),
                               ("rectangles", "ok: 3.5 5.5 5 7 false 2 3 5 8 RectF(2.0, 3.0, 4.0, 4.0) true false true"), ("percent", "ok: a b+マ one&two three \ufffdzz"),
                               ("base64 stream", "ok: Honbako"), ("web page", "refused: IllegalStateException: This extension needs a web browser"),
                               ("empty page:<link rel=\"icon\" href=\"data:,\">|window.localStorage.getItem(\"a;b\")", "ok: null at https://a.example/"),
                               ("empty page:|if (localStorage.getItem('a') === '1') { localStorage.removeItem('a'); }", "ok: null at https://a.example/"),
                               ('empty page:|document.title', "refused: IllegalStateException: This extension needs a web browser"),
                               ('empty page:|localStorage.getItem("a") + fetch("https://a.example/")', "refused: IllegalStateException: This extension needs a web browser"),
                               ('empty page:<script>1</script>|localStorage.getItem("a")', "refused: IllegalStateException: This extension needs a web browser"),
                               ('empty page:<img src="https://a.example/1.png">|localStorage.getItem("a")', "refused: IllegalStateException: This extension needs a web browser"),
                               ("text:", "ok: 40.0 truefalse ff00ff00 ffffffff ffff0000 ff0000ff ffff0000 ffffffff"),
                               ("text:loop", "ok: 40.0 truefalse ff00ff00 ffffffff ffffffff ffffffff ffffffff ffffffff"),
                               ("text:cut", "refused: IllegalArgumentException"), ("text without a font", "refused: UnsupportedOperationException"),
                               ("namespaces:1000", "ok: opened"), ("namespaces:1200", "refused: IllegalStateException")):
            expect(name, bridge, query, outcome)
    finally: bridge.close()

def scenario_unavailable(java, port):
    name = "limits asked for but not possible"
    properties = limits(); del properties["java.security.manager"]
    bridge = Bridge(java, properties)
    try:
        answer = bridge.request("discover")[1]
        check(name, "no extension is run", answer.get("ok") is False and answer.get("errorType") == "sandboxUnavailable", str(answer)[:300])
        check(name, "status says so", bridge.status()["status"] == "unavailable", str(bridge.status()))
    finally: bridge.close()

def scenario_deadline(java, port):
    name = "deadline"
    bridge = Bridge(java, limits({"honbako.bridge.deadline.ms": "4000"}))
    try:
        check(name, "the fixture loads", bridge.request("discover")[1].get("ok"))
        expect(name, bridge, "sleep:200", "ok: slept")
        elapsed, answer = bridge.request(query="sleep:60000")
        check(name, "a request that waits too long fails as a timeout", answer.get("errorType") == "timeout" and 3500 <= elapsed <= 9000, f"{elapsed} ms {answer}")
        time.sleep(1)
        expect(name, bridge, "", "ok: listing")
        elapsed, answer = bridge.request(query="loop")
        check(name, "a request that never ends fails as a timeout", answer.get("errorType") == "timeout" and 3500 <= elapsed <= 9000, f"{elapsed} ms {answer}")
        elapsed, answer = bridge.request(query="")
        check(name, "that extension is refused while it is still running", answer.get("errorType") == "timeout" and elapsed < 1500, f"{elapsed} ms {answer}")
        elapsed, answer = bridge.request("popular", jar="sample", source="7402315906118243501")
        check(name, "other extensions keep working", answer.get("ok") and len(answer["result"]["entries"]) == 8, f"{elapsed} ms {str(answer)[:200]}")
        for copy in ("second", "third"):
            check(name, f"a runaway copy ({copy}) times out", bridge.request(query="loop", jar=copy)[1].get("errorType") == "timeout")
        elapsed, answer = bridge.request(query="", jar="fourth")
        check(name, "with three still running, everything is refused at once", answer.get("errorType") == "timeout" and elapsed < 1500, f"{elapsed} ms {answer}")
    finally: bridge.close()

def scenario_speed(java, port):
    name = "cost"
    timings = {}
    for label, properties in (("off", {"java.io.tmpdir": os.path.join(work, "tmp")}), ("enforced", limits())):
        bridge = Bridge(java, properties)
        try:
            load = bridge.request("discover")[0]
            start = time.time()
            for _ in range(40): bridge.attempt("data:speed")
            timings[label] = (load, int((time.time() - start) * 1000 / 40))
        finally: bridge.close()
    print(f"  first load: {timings['off'][0]} ms off, {timings['enforced'][0]} ms enforced; "
          f"a request that writes and reads two files: {timings['off'][1]} ms off, {timings['enforced'][1]} ms enforced")
    check(name, "limits don't make requests many times slower", timings["enforced"][1] <= timings["off"][1] * 5 + 50, str(timings))

build()
os.makedirs(os.path.join(work, "tmp")); os.makedirs(os.path.join(work, "data", "other.package", "files"))
os.makedirs(os.path.join(work, "www"))
for path, text in ((os.path.join(work, "data", "other.package", "files", "secret.txt"), "another extension's file"),
                   (os.path.join(work, "keep.txt"), "keep"), (os.path.join(work, "www", "hello.txt"), "hello")):
    with open(path, "w") as file: file.write(text)
server = subprocess.Popen([sys.executable, "-I", "-u", "-m", "http.server", "0", "--bind", "127.0.0.1", "--directory", os.path.join(work, "www")],
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
port = int(server.stdout.readline().split("port ")[1].split()[0])
scenarios = [scenario_enforce, scenario_hosts, scenario_report, scenario_off, scenario_notes, scenario_addresses, scenario_unavailable, scenario_deadline, scenario_speed]
try:
    for java in javas:
        version = subprocess.run([java, "-version"], capture_output=True, text=True).stderr.strip().splitlines()
        print(f"== {java}\n   {version[-1] if version else ''}")
        for scenario in scenarios:
            if options.only and options.only not in scenario.__name__: continue
            print(f"- {scenario.__name__[9:]}")
            try: scenario(java, port)
            except Exception as error: check(scenario.__name__, "ran to the end", False, repr(error)[:300])
finally:
    server.kill()
    if options.keep: print("kept", work)
    else: shutil.rmtree(work, ignore_errors=True)
print(f"\n{checks - len(failures)} of {checks} checks passed")
for failure in failures: print("FAILED", failure)
sys.exit(1 if failures else 0)
