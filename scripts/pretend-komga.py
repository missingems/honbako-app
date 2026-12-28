#!/usr/bin/env python3
import base64, http.server, io, json, os, random, sys, threading, time, urllib.parse, zipfile
from PIL import Image, ImageDraw, ImageFont

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8788
DELAY = int(sys.argv[2]) / 1000 if len(sys.argv) > 2 else 0.15
LOG = open(sys.argv[3], "a", buffering=1) if len(sys.argv) > 3 else sys.stderr
SERIES, PAGES, PER_LIST = 240, 24, 40
FONT = "/System/Library/Fonts/Helvetica.ttc"
made, lock, places = {}, threading.Lock(), {}
TEXT = 40

def novel(name):
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w") as book:
        book.writestr("mimetype", "application/epub+zip")
        book.writestr("META-INF/container.xml", '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>'
                      '<rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
        items = "".join(f'<item id="c{n}" href="c{n}.xhtml" media-type="application/xhtml+xml"/>' for n in range(1, 4))
        spine = "".join(f'<itemref idref="c{n}"/>' for n in range(1, 4))
        book.writestr("book.opf", '<package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
                      f"<dc:title>{name}</dc:title><dc:language>en</dc:language></metadata><manifest>{items}</manifest><spine>{spine}</spine></package>")
        for n in range(1, 4):
            lines = "".join(f"<p>The boat was made of paper, and it was day {d}. Nobody had told it that paper sinks. "
                            "It went past the mill, the bridge and the last of the lamps, and the water was kind to it.</p>" for d in range(1, 13))
            book.writestr(f"c{n}.xhtml", f'<html xmlns="http://www.w3.org/1999/xhtml"><body><h1>Part {n}</h1>{lines}</body></html>')
    return data.getvalue()

def picture(kind, number, size, label):
    with lock:
        if (kind, number) in made:
            return made[kind, number]
    rng = random.Random(f"{kind}{number}")
    small = Image.effect_noise((size[0] // 4, size[1] // 4), 60).resize(size).convert("RGB")
    tint = Image.new("RGB", size, tuple(rng.randrange(60, 220) for _ in range(3)))
    image = Image.blend(tint, small, 0.25 if kind == "cover" else 0.12)
    draw = ImageDraw.Draw(image)
    for _ in range(14):
        x, y = rng.randrange(size[0]), rng.randrange(size[1])
        draw.ellipse((x, y, x + rng.randrange(60, 400), y + rng.randrange(60, 400)), outline="white", width=8)
    draw.text((size[0] / 2, size[1] / 2), label, font=ImageFont.truetype(FONT, size[0] // 6), fill="white", anchor="mm")
    data = io.BytesIO()
    image.save(data, "JPEG", quality=88)
    with lock:
        made[kind, number] = data.getvalue()
    return data.getvalue()

def series(n):
    return {"id": f"s{n}", "name": f"Pretend Book {n}", "booksCount": 40, "libraryId": "one",
            "metadata": {"status": "ONGOING", "title": f"Pretend Book {n}", "summary": "Drawn for testing.",
                         "readingDirection": "RIGHT_TO_LEFT", "genres": ["Test"], "tags": []},
            "booksMetadata": {"authors": [{"name": "Nobody", "role": "writer"}], "tags": [], "summary": ""}}

def book(s, n):
    return {"id": f"{s}-b{n}", "seriesId": s, "readProgress": places.get(f"{s}-b{n}"), "seriesTitle": s, "name": f"Chapter {n}", "created": "2026-01-01T00:00:00Z",
            "fileHash": "first", "media": {"mediaType": "application/epub+zip", "mediaProfile": "EPUB", "epubDivinaCompatible": False, "pagesCount": 9}
            if n == TEXT else {"mediaType": "application/zip", "mediaProfile": "DIVINA", "pagesCount": PAGES},
            "metadata": {"title": f"Chapter {n}", "number": str(n), "numberSort": n, "releaseDate": "2026-01-01", "authors": [], "tags": []}}

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_): pass

    def answer(self, body, kind="application/json", status=200):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def handle_one(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(length) or b"{}") if length else {}
        url = urllib.parse.urlparse(self.path)
        query = urllib.parse.parse_qs(url.query)
        parts = url.path.strip("/").split("/")[2:]
        LOG.write(f"{time.time():.3f} {self.command} {url.path}{'?' + url.query if url.query else ''}\n")
        time.sleep(DELAY)
        user = base64.b64decode((self.headers.get("Authorization") or "").removeprefix("Basic ")).decode().split(":")[0]
        if parts == ["users", "me"] and not user or user != os.environ.get("EMAIL", user):
            return self.answer({"error": "Unauthorized", "status": 401}, status=401)
        if parts == ["users", "me"]:
            return self.answer({"id": "one", "email": user})
        if parts[-1:] == ["read-progress"]:
            if self.command == "DELETE":
                places.pop(parts[1], None)
            else:
                done = body.get("completed", False)
                places[parts[1]] = {"page": body.get("page", PAGES), "completed": done,
                                    "lastModified": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}
            return self.answer(b"", status=204)
        if parts[-1:] == ["tachiyomi"]:
            return self.answer({"lastReadContinuousNumberSort": 0, "maxNumberSort": 40, "booksCount": 40})
        if parts[0] == "series" and parts[-1] == "books":
            return self.answer({"content": [book(parts[1], n) for n in range(1, 41)], "totalPages": 1})
        if parts[-1:] == ["thumbnail"]:
            n = int(parts[1].split("-")[0][1:])
            return self.answer(picture("cover", n, (1000, 1500), str(n)), "image/jpeg")
        if parts[:2] == ["series", "list"]:
            page = int(query.get("page", ["0"])[0])
            shown = [series(n) for n in range(page * PER_LIST + 1, min(SERIES, (page + 1) * PER_LIST) + 1)]
            return self.answer({"content": shown, "totalPages": SERIES // PER_LIST})
        if parts[:2] == ["books", "list"]:
            found = [c["seriesId"]["value"] for c in body.get("condition", {}).get("allOf", []) if "seriesId" in c]
            return self.answer({"content": [book(found[0], n) for n in range(40, 0, -1)] if found else [], "totalPages": 1})
        if parts[0] == "books" and parts[1].endswith(f"-b{TEXT}") and parts[-1] == "pages":
            return self.answer([])
        if parts[0] == "books" and parts[-1] == "file":
            if os.environ.get("NO_DOWNLOADS"):
                return self.answer({"error": "Forbidden", "status": 403}, status=403)
            return self.answer(novel(parts[1]), "application/epub+zip")
        if parts[0] == "books" and parts[-1] == "pages":
            return self.answer([{"number": n, "mediaType": "image/jpeg"} for n in range(1, PAGES + 1)])
        if parts[0] == "books" and len(parts) > 3 and parts[2] == "pages":
            n = int(parts[3])
            return self.answer(picture("page", n, (1600, 2400), f"page {n}"), "image/jpeg")
        if parts[0] == "books" and len(parts) == 2 and "-b" in parts[1]:
            s, n = parts[1].split("-b")
            return self.answer(book(s, int(n)))
        if parts[0] == "series" and len(parts) == 2 and parts[1].startswith("s") and parts[1][1:].isdigit():
            return self.answer(series(int(parts[1][1:])))
        if parts[0] == "libraries":
            return self.answer([{"id": "one", "name": "Everything"}])
        self.answer([])

    do_GET = do_POST = do_PATCH = do_PUT = do_DELETE = handle_one

class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 64

Server(("127.0.0.1", PORT), Handler).serve_forever()
