@testable import Honbako
import Foundation
import HonbakoKit
import Testing
import UIKit
import UniformTypeIdentifiers
import ZIPFoundation

struct HonbakoLocalEPUBTests {
    private static let container = """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """

    private static func makeEPUB(_ files: [String: Data]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("epub-\(UUID().uuidString).epub")
        let archive = try Archive(url: url, accessMode: .create)
        var all = files
        all["META-INF/container.xml"] = Data(container.utf8)
        all["mimetype"] = Data("application/epub+zip".utf8)
        for (path, data) in all.sorted(by: { $0.key < $1.key }) {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return url
    }

    private static func png() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 6)).pngData { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 6))
        }
    }

    @Test("A novel becomes one Markdown page in spine order, with ruby readings dropped")
    func novel() throws {
        let opf = """
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                <dc:title>The Quiet Shelf</dc:title><dc:creator>A. Writer</dc:creator>
                <dc:description>&lt;p&gt;A short &lt;b&gt;story&lt;/b&gt;.&lt;/p&gt;</dc:description><dc:language>en</dc:language>
                <meta name="cover" content="cover"/>
              </metadata>
              <manifest>
                <item id="cover" href="images/cover.png" media-type="image/png"/>
                <item id="one" href="text/one.xhtml" media-type="application/xhtml+xml"/>
                <item id="two" href="text/two%20b.xhtml" media-type="application/xhtml+xml"/>
              </manifest>
              <spine><itemref idref="two"/><itemref idref="one"/></spine>
            </package>
            """
        let two = """
            <html xmlns="http://www.w3.org/1999/xhtml"><head><title>skip me</title><style>p{}</style></head>
            <body><h1>Chapter&nbsp;1</h1><p>It was <em>late</em> &amp; quiet.<br/>Very quiet.</p>
            <p><ruby>本<rt>ほん</rt></ruby>箱 * not a list</p><p>1. Not a list either</p></body></html>
            """
        let one = "<html><body><p>The end.</p></body></html>"
        let url = try Self.makeEPUB([
            "OEBPS/content.opf": Data(opf.utf8), "OEBPS/text/one.xhtml": Data(one.utf8),
            "OEBPS/text/two b.xhtml": Data(two.utf8), "OEBPS/images/cover.png": Self.png()
        ])
        defer { try? FileManager.default.removeItem(at: url) }

        let book = try #require(LocalEPUB(url: url))
        #expect(book.title == "The Quiet Shelf")
        #expect(book.creators == ["A. Writer"])
        #expect(book.summary == "A short story.")
        #expect(book.coverPath == "OEBPS/images/cover.png")
        #expect(LocalEPUB.coverPath(of: url) == book.coverPath, "Found without reading the book")
        guard case let .text(markdown) = book.layout else {
            Issue.record("Expected text, got \(book.layout)")
            return
        }
        #expect(markdown == [
            "## Chapter 1",
            "It was late & quiet.  \nVery quiet.",
            "本箱 \\* not a list",
            "1\\. Not a list either",
            "The end."
        ].joined(separator: "\n\n"))
        #expect(!markdown.contains("skip me"))

        let pages = BookFile.pages(of: url)
        #expect(pages.count == 1)
        #expect(book.comicInfo.series == "The Quiet Shelf")
        #expect(book.comicInfo.manga == nil)
    }

    @Test("Titles marked only by a bigger font become headings, and pictures stay in the text")
    @MainActor
    func styledTitlesAndPictures() throws {
        let opf = """
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="2.0">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Ash</dc:title></metadata>
              <manifest>
                <item id="css" href="style.css" media-type="text/css"/>
                <item id="one" href="text/one.html" media-type="application/xhtml+xml"/>
                <item id="map" href="images/map.png" media-type="image/png"/>
              </manifest>
              <spine><itemref idref="one"/></spine>
            </package>
            """
        let css = """
            @namespace h "http://www.w3.org/1999/xhtml";
            .body { display: block; font-size: 1em }
            /* a comment { font-size: 9em } */
            .number { font-size: 1.29167em }
            .part, h|p.part { font-size: 1.83333em }
            .caps { font-size: 0.625em }
            .lead::first-letter { font-size: 3em }
            """
        let body = String(repeating: "Plain sentences of the story go on for a while. ", count: 6)
        let one = """
            <html xmlns="http://www.w3.org/1999/xhtml"><head><style type="text/css">.aside { font-size: 120% }</style></head>
            <body class="body"><p><img src="../images/map.png"/></p>
            <p class="part">Part One</p>
            <p><span class="number"><span class="bold">1</span></span></p>
            <p><span class="number">A</span><span class="caps">SH FELL</span> from the sky.</p>
            <p class="lead">\(body)</p>
            <p class="aside">A noted aside</p>
            <p style="font-size: 1.5em">Inline title</p>
            <p><span class="number">Mostly big</span> but not all of it.</p></body></html>
            """
        let url = try Self.makeEPUB([
            "OEBPS/content.opf": Data(opf.utf8), "OEBPS/style.css": Data(css.utf8),
            "OEBPS/text/one.html": Data(one.utf8), "OEBPS/images/map.png": Self.png()
        ])
        defer { try? FileManager.default.removeItem(at: url) }

        let book = try #require(LocalEPUB(url: url))
        guard case let .text(markdown) = book.layout else {
            Issue.record("Expected text, got \(book.layout)")
            return
        }
        #expect(markdown == [
            "![](honbako-epub-image:///OEBPS/images/map.png)",
            "## Part One",
            "### 1",
            "ASH FELL from the sky.",
            body.trimmingCharacters(in: .whitespaces),
            "### A noted aside",
            "### Inline title",
            "Mostly big but not all of it."
        ].joined(separator: "\n\n"))
        #expect(book.textImages == ["OEBPS/images/map.png"])

        let pages = BookFile.pages(of: url)
        guard case let .written(text)? = pages.first?.leaf else {
            Issue.record("Expected a text page, got \(pages)")
            return
        }
        #expect(!text.contains(LocalEPUB.imageLinkPrefix))
        let link = try #require(text.firstRange(of: "file://").map { text[$0.lowerBound...].prefix { $0 != ")" } })
        let picture = try #require(URL(string: String(link)))
        defer { try? FileManager.default.removeItem(at: picture.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()) }
        #expect(FileManager.default.fileExists(atPath: picture.path))
        let laidOut = Typesetter().sheets(of: text, on: CGSize(width: 400, height: 4000))
        var attachments = 0
        for page in laidOut {
            page.text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: page.text.length)) { value, _, _ in
                if value != nil { attachments += 1 }
            }
        }
        #expect(attachments == 1)

        let folder = picture.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let kept = folder.appendingPathComponent("book.json")
        let reading = try String(contentsOf: kept, encoding: .utf8)
        #expect(reading.contains("Part One"))
        #expect(!reading.contains(folder.lastPathComponent), "The folder can move, so its path is not kept")
        #expect(Self.text(BookFile.pages(of: url)) == text)
        try reading.replacingOccurrences(of: "Part One", with: "Part Two").write(to: kept, atomically: true, encoding: .utf8)
        #expect(Self.text(BookFile.pages(of: url))?.contains("Part Two") == true, "The kept reading is used")
        try FileManager.default.removeItem(at: picture)
        #expect(!BookFile.pages(of: url).isEmpty)
        #expect(FileManager.default.fileExists(atPath: picture.path))
        try Data("not a reading".utf8).write(to: kept)
        #expect(Self.text(BookFile.pages(of: url)) == text)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -5000)], ofItemAtPath: url.path)
        let again = try #require(Self.text(BookFile.pages(of: url)))
        #expect(again != text && again.contains("Part One"), "Its pictures lie in a folder of its own")
        if let link = again.firstRange(of: "file://").map({ again[$0.lowerBound...].prefix { $0 != ")" } }), let other = URL(string: String(link)) {
            try? FileManager.default.removeItem(at: other.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
        }
    }

    @Test("A book that doesn't name its cover wears its first page that is a picture", arguments: [true, false])
    func unnamedCover(hasPicturePage: Bool) throws {
        let opf = """
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Unnamed</dc:title></metadata>
              <manifest>
                <item id="one" href="one.xhtml" media-type="application/xhtml+xml"/>
                <item id="two" href="two.xhtml" media-type="application/xhtml+xml"/>
                <item id="three" href="three.xhtml" media-type="application/xhtml+xml"/>
                <item id="map" href="map.png" media-type="image/png"/><item id="plate" href="plate.png" media-type="image/png"/>
              </manifest>
              <spine><itemref idref="one"/><itemref idref="two"/><itemref idref="three"/></spine>
            </package>
            """
        let story = String(repeating: "The story goes on for a while. ", count: 5)
        let plate = #"<html><body><svg:svg><svg:IMAGE xlink:href="plate.png"/></svg:svg></body></html>"#
        let url = try Self.makeEPUB([
            "OEBPS/content.opf": Data(opf.utf8), "OEBPS/map.png": Self.png(), "OEBPS/plate.png": Self.png(),
            "OEBPS/one.xhtml": Data("<html><body><p>\(story)</p></body></html>".utf8),
            "OEBPS/two.xhtml": Data("<html><body><p>\(story)<img src=\"map.png\"/></p></body></html>".utf8),
            "OEBPS/three.xhtml": Data((hasPicturePage ? plate : "<html><body><p>\(story)</p></body></html>").utf8)
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(LocalEPUB.coverPath(of: url) == (hasPicturePage ? "OEBPS/plate.png" : nil))
        #expect(LocalEPUB(url: url)?.coverPath == LocalEPUB.coverPath(of: url), "The same as in the book read whole")
    }

    @Test("A comic EPUB becomes its pictures in order and keeps right-to-left")
    func comic() throws {
        let opf = """
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Manga</dc:title>
                <meta property="rendition:layout">pre-paginated</meta></metadata>
              <manifest>
                <item id="p1" href="p1.xhtml" media-type="application/xhtml+xml"/>
                <item id="p2" href="p2.xhtml" media-type="application/xhtml+xml"/>
                <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
                <item id="i1" href="img/1.png" media-type="image/png" properties="cover-image"/>
                <item id="i2" href="img/2.png" media-type="image/png"/>
              </manifest>
              <spine page-progression-direction="rtl">
                <itemref idref="p1"/><itemref idref="nav" linear="no"/><itemref idref="p2"/>
              </spine>
            </package>
            """
        func page(_ image: String) -> Data {
            Data("""
                <html xmlns="http://www.w3.org/1999/xhtml"><body><svg xmlns:xlink="http://www.w3.org/1999/xlink">
                <image xlink:href="\(image)"/></svg></body></html>
                """.utf8)
        }
        let url = try Self.makeEPUB([
            "OEBPS/content.opf": Data(opf.utf8), "OEBPS/p1.xhtml": page("img/1.png"),
            "OEBPS/p2.xhtml": page("./img/../img/2.png"),
            "OEBPS/nav.xhtml": Data("<html><body><p>Contents</p></body></html>".utf8),
            "OEBPS/img/1.png": Self.png(), "OEBPS/img/2.png": Self.png()
        ])
        defer { try? FileManager.default.removeItem(at: url) }

        let book = try #require(LocalEPUB(url: url))
        #expect(book.layout == .images(["OEBPS/img/1.png", "OEBPS/img/2.png"]))
        #expect(book.rightToLeft == true)
        #expect(book.coverPath == "OEBPS/img/1.png")
        #expect(LocalEPUB.coverPath(of: url) == book.coverPath)
        #expect(book.comicInfo.manga == .yesAndRightToLeft)
        let pages = BookFile.pages(of: url)
        #expect(pages.map(\.leaf) == [
            .packed("OEBPS/img/1.png", in: url), .packed("OEBPS/img/2.png", in: url)
        ])
        #expect(BookFile.pages(of: url).map(\.leaf) == pages.map(\.leaf))
    }

    @Test("A volume names its series and number from EPUB 3 collections or Calibre's tags")
    func seriesVolume() throws {
        func book(_ metadata: String) throws -> LocalEPUB {
            let opf = """
                <?xml version="1.0" encoding="UTF-8"?>
                <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
                  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">\(metadata)</metadata>
                  <manifest><item id="one" href="one.xhtml" media-type="application/xhtml+xml"/></manifest>
                  <spine><itemref idref="one"/></spine>
                </package>
                """
            let url = try Self.makeEPUB([
                "OEBPS/content.opf": Data(opf.utf8),
                "OEBPS/one.xhtml": Data("<html><body><p>Text.</p></body></html>".utf8)
            ])
            defer { try? FileManager.default.removeItem(at: url) }
            return try #require(LocalEPUB(url: url))
        }

        let collection = try book("""
            <dc:title>Lantern Street, Volume 2</dc:title>
            <meta property="belongs-to-collection" id="box">Lantern Street Box</meta>
            <meta refines="#box" property="collection-type">set</meta>
            <meta property="belongs-to-collection" id="series">Lantern Street</meta>
            <meta refines="#series" property="collection-type">series</meta>
            <meta refines="#series" property="group-position">2</meta>
            """)
        #expect(collection.comicInfo.series == "Lantern Street")
        #expect(collection.comicInfo.title == "Lantern Street, Volume 2")
        #expect(collection.comicInfo.volume == 2)

        let calibre = try book("""
            <dc:title>Night Ferry 3</dc:title>
            <meta name="calibre:series" content="Night Ferry"/><meta name="calibre:series_index" content="3.0"/>
            """)
        #expect(calibre.comicInfo.series == "Night Ferry")
        #expect(calibre.comicInfo.volume == 3)

        let standalone = try book("<dc:title>The Quiet Orchard</dc:title>")
        #expect(standalone.series == nil)
        #expect(standalone.comicInfo.series == "The Quiet Orchard")
        #expect(standalone.comicInfo.volume == nil)
    }

    @Test("Paths resolve against the document's folder and drop fragments")
    func resolving() {
        #expect(LocalEPUB.resolve("../img/a%20b.png#x", relativeTo: "OEBPS/text/c.xhtml") == "OEBPS/img/a b.png")
        #expect(LocalEPUB.resolve("https://example.com/a.png", relativeTo: "OEBPS/c.xhtml") == nil)
        #expect(LocalEPUB.resolve("c.xhtml", relativeTo: "content.opf") == "c.xhtml")
    }

    @Test("A folder EPUB, as Books and iCloud Drive keep them, imports like a file")
    func folderEPUB() async throws {
        let opf = """
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Folder Book</dc:title></metadata>
              <manifest><item id="one" href="text/one.xhtml" media-type="application/xhtml+xml"/></manifest>
              <spine><itemref idref="one"/></spine>
            </package>
            """
        let files: [String: Data] = [
            "mimetype": Data("application/epub+zip".utf8),
            "META-INF/container.xml": Data(Self.container.utf8),
            "OEBPS/content.opf": Data(opf.utf8),
            "OEBPS/text/one.xhtml": Data("<html><body><p>From a folder.</p></body></html>".utf8),
            ".DS_Store": Data([0]),
        ]
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("epub-folder-\(UUID().uuidString)")
        let folder = parent.appendingPathComponent("Folder Book.epub", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        for (path, data) in files {
            let file = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }

        let info = try #require(await PickedFile.look(at: folder))
        #expect(info.kind == .epub)
        #expect(info.isText)
        #expect(info.name == "Folder Book.epub")
        #expect(!info.url.isDirectory)
        let book = try #require(LocalEPUB(url: info.url))
        #expect(book.title == "Folder Book")
        let archive = try Archive(url: info.url, accessMode: .read)
        let paths = archive.map(\.path)
        #expect(paths.first == "mimetype")
        #expect(archive["mimetype"]?.isCompressed == false)
        #expect(!paths.contains(".DS_Store"))
        #expect(UTType(LocalEPUB.folderType) != nil)
        let folderType = try #require(try folder.resourceValues(forKeys: [.contentTypeKey]).contentType)
        #expect(LocalEPUB.folderTypes.contains { folderType.conforms(to: $0) })
        try? FileManager.default.removeItem(at: info.url.deletingLastPathComponent())
    }

    @Test("Something that isn't an EPUB isn't read as one")
    func notEPUB() throws {
        let url = try Self.makeEPUB([:])
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(LocalEPUB(url: url) == nil)
        #expect(BookFile.Kind(rawValue: "epub") != nil)
    }

    @Test("A book whose pages a shop has locked isn't opened; one with only its fonts scrambled is")
    func lockedBook() throws {
        func list(_ path: String) -> Data {
            Data("""
                <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
                <enc:EncryptedData><enc:CipherData><enc:CipherReference URI="\(path)"/></enc:CipherData></enc:EncryptedData></encryption>
                """.utf8)
        }
        for (path, opens) in [("OEBPS/text/c1.xhtml", false), ("OEBPS/fonts/a.otf", true)] {
            var files = Self.novelFiles(nav: true, ncx: false)
            files["META-INF/encryption.xml"] = list(path)
            let url = try Self.makeEPUB(files)
            defer { try? FileManager.default.removeItem(at: url) }
            #expect((LocalEPUB(url: url) != nil) == opens, "\(path)")
        }
    }

    private static func text(_ pages: [HonbakoKit.Page]) -> String? {
        guard pages.count == 1, case let .written(text) = pages[0].leaf else { return nil }
        return text
    }

    private static func novelPackage(nav: Bool, ncx: Bool) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Parts</dc:title></metadata>
          <manifest>
            \(nav ? #"<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>"# : "")
            \(ncx ? #"<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"# : "")
            <item id="front" href="text/front.xhtml" media-type="application/xhtml+xml"/>
            <item id="c1" href="text/c1.xhtml" media-type="application/xhtml+xml"/>
            <item id="note" href="text/note.xhtml" media-type="application/xhtml+xml"/>
            <item id="c2" href="text/c2.xhtml" media-type="application/xhtml+xml"/>
            <item id="ads" href="text/ads.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine\(ncx ? #" toc="ncx""# : "")><itemref idref="front"/><itemref idref="c1"/><itemref idref="note"/>
            <itemref idref="c2"/><itemref idref="ads"/></spine>
        </package>
        """
    }

    private static func novelFiles(nav: Bool, ncx: Bool) -> [String: Data] {
        var files: [String: Data] = ["OEBPS/content.opf": Data(novelPackage(nav: nav, ncx: ncx).utf8)]
        for (name, text) in [("front", "Front matter."), ("c1", "One begins."), ("note", "A note."),
                             ("c2", "Two begins."), ("ads", "More books.")] {
            files["OEBPS/text/\(name).xhtml"] = Data("<html><body><p>\(text)</p></body></html>".utf8)
        }
        if nav {
            files["OEBPS/nav.xhtml"] = Data("""
                <html xmlns:epub="http://www.idpf.org/2007/ops"><body>
                <nav epub:type="toc"><ol>
                  <li><a href="text/ads.xhtml">More&nbsp;Books</a></li>
                  <li><a href="text/c1.xhtml"><span>Chapter</span> 1</a></li>
                  <li><a href="text/c1.xhtml#middle">Chapter 1, later</a></li>
                  <li><a href="text/c2.xhtml">Chapter 2</a></li>
                </ol></nav>
                <nav epub:type="landmarks"><ol><li><a href="text/front.xhtml">Start</a></li></ol></nav>
                </body></html>
                """.utf8)
        }
        if ncx {
            files["OEBPS/toc.ncx"] = Data("""
                <?xml version="1.0"?><ncx xmlns="http://www.daisy.org/z3986/2005/ncx/">
                <docTitle><text>Parts</text></docTitle><navMap>
                <navPoint id="a"><navLabel><text>First</text></navLabel><content src="text/c1.xhtml"/></navPoint>
                <navPoint id="b"><navLabel><text>Second</text></navLabel><content src="text/c2.xhtml"/></navPoint>
                </navMap></ncx>
                """.utf8)
        }
        return files
    }

    @Test("A novel's contents list splits it into parts in reading order, front matter joining the first")
    func parts() throws {
        let url = try Self.makeEPUB(Self.novelFiles(nav: true, ncx: true))
        defer { try? FileManager.default.removeItem(at: url) }
        let book = try #require(LocalEPUB(url: url))
        #expect(book.sections.map(\.title) == ["Chapter 1", "Chapter 2", "More Books"])
        #expect(book.sections.map(\.markdown) == ["Front matter.\n\nOne begins.\n\nA note.", "Two begins.", "More books."])
        guard case let .text(whole) = book.layout else { Issue.record("Expected text"); return }
        #expect(whole == "Front matter.\n\nOne begins.\n\nA note.\n\nTwo begins.\n\nMore books.")
        let text = try #require(Self.text(book.pages(archiveURL: url)))
        #expect(ReaderTextContents.decode(text)?.map(\.title) == ["Chapter 1", "Chapter 2", "More Books"])
        #expect(ReaderTextContents.decode(text)?.map(\.markdown) == book.sections.map(\.markdown))
        #expect(ReaderTextContents.plain(text) == whole)
    }

    @Test("Without a navigation document the NCX names the parts; without either the book stays whole")
    func partsFallback() throws {
        let ncx = try Self.makeEPUB(Self.novelFiles(nav: false, ncx: true))
        let neither = try Self.makeEPUB(Self.novelFiles(nav: false, ncx: false))
        defer { try? FileManager.default.removeItem(at: ncx); try? FileManager.default.removeItem(at: neither) }
        #expect(try #require(LocalEPUB(url: ncx)).sections.map(\.title) == ["First", "Second"])
        #expect(try #require(LocalEPUB(url: neither)).sections.isEmpty)
    }

    @Test("Text without a contents list reads as before, and titles can't break the format")
    func contentsFormat() {
        #expect(ReaderTextContents.decode("Plain text.") == nil)
        #expect(ReaderTextContents.plain("Plain text.") == "Plain text.")
        let text = ReaderTextContents.encode([.init(title: "One\nline", markdown: "A\n\nB"), .init(title: "Two", markdown: "")])
        #expect(ReaderTextContents.decode(text) == [.init(title: "One line", markdown: "A\n\nB"), .init(title: "Two", markdown: "")])
        #expect(ReaderTextContents.plain(text) == "A\n\nB")
    }
}
