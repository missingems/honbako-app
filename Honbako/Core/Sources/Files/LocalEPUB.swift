import CryptoKit
import Foundation
import UniformTypeIdentifiers
import HonbakoKit
import ZIPFoundation

struct LocalEPUB {
    enum Layout: Equatable {
        case images([String])
        case text(String)
    }

    let title: String?
    let series: String?
    let seriesPosition: Float?
    let creators: [String]
    let summary: String?
    let language: String?
    let rightToLeft: Bool?
    let layout: Layout
    let coverPath: String?
    let textImages: [String]
    let sections: [Section]

    struct Section: Equatable {
        let title: String
        let markdown: String
    }

    static let fileExtension = "epub"

    static func isEPUB(_ url: URL) -> Bool { url.pathExtension.lowercased() == fileExtension }

    static let folderType = "org.idpf.epub-folder"

    static var folderTypes: [UTType] {
        [UTType(folderType), UTType("com.apple.ibooks.epub"),
         UTType(filenameExtension: fileExtension, conformingTo: .package)].compactMap { $0 }
    }

    static func packagedFolder(_ folder: URL) throws -> URL {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("EPUBFolder-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(folder.lastPathComponent)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let archive = try Archive(url: file, accessMode: .create)
        let base = folder.standardizedFileURL
        let mimetype = base.appendingPathComponent("mimetype")
        if FileManager.default.fileExists(atPath: mimetype.path) {
            try archive.addEntry(with: "mimetype", relativeTo: base, compressionMethod: .none)
        }
        guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey],
                                                          options: [.skipsHiddenFiles]) else {
            throw CocoaError(.fileReadUnknown)
        }
        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        for case let item as URL in walker {
            guard (try? item.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let path = String(item.standardizedFileURL.path.dropFirst(prefix.count))
            guard !path.isEmpty, path != "mimetype" else { continue }
            try archive.addEntry(with: path, relativeTo: base, compressionMethod: .deflate)
        }
        return file
    }

    var pageCount: Int {
        switch layout {
        case let .images(paths): paths.count
        case .text: 1
        }
    }

    var isEmpty: Bool {
        switch layout {
        case let .images(paths): paths.isEmpty
        case let .text(text): text.isEmpty
        }
    }

    func pages(archiveURL: URL) -> [HonbakoKit.Page] { reading.pages(archiveURL: archiveURL) }

    private var reading: Reading {
        switch layout {
        case let .images(paths): return Reading(images: paths)
        case let .text(whole):
            let text = sections.count >= 2
                ? ReaderTextContents.encode(sections.map { .init(title: $0.title, markdown: $0.markdown) })
                : whole
            return Reading(text: text, textImages: textImages)
        }
    }

    static func pages(of url: URL) -> [HonbakoKit.Page] { reading(of: url)?.pages(archiveURL: url) ?? [] }

    private static func reading(of url: URL) -> Reading? {
        let file = cacheFolder(for: url)?.appendingPathComponent("book.json")
        if let file, let data = try? Data(contentsOf: file), let kept = try? JSONDecoder().decode(Reading.self, from: data),
           kept.version == Reading.currentVersion { return kept }
        guard let made = LocalEPUB(url: url)?.reading else { return nil }
        if let file, !made.isEmpty, let data = try? JSONEncoder().encode(made) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        return made
    }

    private struct Reading: Codable {
        var version = currentVersion
        var images: [String]?
        var text = ""
        var textImages: [String] = []

        static let currentVersion = "1-\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")"

        var isEmpty: Bool { images?.isEmpty ?? text.isEmpty }

        func pages(archiveURL: URL) -> [HonbakoKit.Page] {
            if let images { return images.map { HonbakoKit.Page(.packed($0, in: archiveURL)) } }
            return text.isEmpty ? [] : [HonbakoKit.Page(.written(linkingImages(archiveURL: archiveURL)))]
        }

        private func linkingImages(archiveURL: URL) -> String {
            guard !textImages.isEmpty, text.contains(imageLinkPrefix), let folder = cacheFolder(for: archiveURL) else { return text }
            let missing = textImages.filter { !FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
            if !missing.isEmpty {
                guard let entries = Entries(url: archiveURL) else { return text }
                for path in missing {
                    guard let data = entries.data(at: path) else { continue }
                    let file = folder.appendingPathComponent(path)
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? data.write(to: file, options: .atomic)
                }
            }
            let base = folder.absoluteString.hasSuffix("/") ? folder.absoluteString : folder.absoluteString + "/"
            return text.replacingOccurrences(of: imageLinkPrefix, with: base)
        }
    }

    static let imageLinkPrefix = "honbako-epub-image:///"

    private static func cacheFolder(for archive: URL) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let attributes = try? FileManager.default.attributesOfItem(atPath: archive.path) else { return nil }
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let identity = "\(archive.standardizedFileURL.path)|\(size)|\(modified)"
        let key = SHA256.hash(data: Data(identity.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return caches.appendingPathComponent("EPUBImages", isDirectory: true).appendingPathComponent(key, isDirectory: true)
    }

    var comicInfo: ComicInfo {
        var info = ComicInfo()
        info.series = series ?? title
        info.title = title
        info.volume = seriesPosition.flatMap { $0.rounded() == $0 ? Int($0) : nil }
        info.summary = summary
        info.writer = creators.isEmpty ? nil : creators.joined(separator: ", ")
        info.languageIso = language
        if case .images = layout {
            info.manga = switch rightToLeft {
            case true?: .yesAndRightToLeft
            case false?: .no
            case nil: nil
            }
        }
        return info
    }

    init?(url: URL) {
        guard let archive = try? Archive(url: url, accessMode: .read) as Archive else { return nil }
        self.init(archive: archive)
    }

    init?(archive: Archive) {
        let entries = Entries(archive)
        guard
            let containerData = entries.data(at: "META-INF/container.xml"),
            let packagePath = Self.packagePath(from: containerData),
            let packageData = entries.data(at: packagePath),
            let package = Package(data: packageData, path: packagePath),
            Self.lockedPaths(in: entries).isDisjoint(with: package.spine)
        else { return nil }

        title = package.title
        series = package.series
        seriesPosition = package.seriesPosition
        creators = package.creators
        summary = package.summary.map { Self.plainText(fromHTML: $0) }.flatMap { $0.isEmpty ? nil : $0 }
        language = package.language
        rightToLeft = package.direction.map { $0 == "rtl" }

        var styles = CSSFontSizes()
        for path in package.stylesheets {
            if let data = entries.data(at: path), let css = String(data: data, encoding: .utf8) { styles.add(css) }
        }
        let read = Self.documents(at: package.spine, in: entries, styles: styles)
        let documents = read.map(\.document)
        let pictures = documents.filter(\.isPicture)
        let isComic = !documents.isEmpty && (package.isPrePaginated || Double(pictures.count) >= Double(documents.count) * 0.6)
        if isComic {
            layout = .images(pictures.flatMap(\.images).filter(entries.contains))
            textImages = []
            sections = []
        } else {
            var letters: [Double: Int] = [:]
            for document in documents { letters.merge(document.lettersByScale, uniquingKeysWith: +) }
            let bodyScale = letters.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? 1
            let parts = documents.map { $0.markdown(bodyScale: bodyScale) }
            layout = .text(parts.filter { !$0.isEmpty }.joined(separator: "\n\n"))
            let titles = Self.contentsTitles(navPath: package.navPath, ncxPath: package.ncxPath, in: entries)
            sections = Self.group(read.map(\.path), titles: titles).compactMap { group in
                let markdown = group.indices.map { parts[$0] }.filter { !$0.isEmpty }.joined(separator: "\n\n")
                return markdown.isEmpty ? nil : Section(title: group.title, markdown: markdown)
            }
            var seen: Set<String> = []
            textImages = documents.flatMap(\.images).filter { entries.contains($0) && seen.insert($0).inserted }
        }

        let firstPicture = pictures.first?.images.first
        coverPath = [package.coverPath, firstPicture].compactMap { $0 }.first(where: entries.contains)
    }

    private static func documents(at spine: [String], in entries: Entries,
                                  styles: CSSFontSizes) -> [(path: String, document: Document)] {
        let sources = spine.compactMap { path in entries.data(at: path).map { (path: path, data: $0) } }
        var read = [Document?](repeating: nil, count: sources.count)
        read.withUnsafeMutableBufferPointer { read in
            nonisolated(unsafe) let read = read
            DispatchQueue.concurrentPerform(iterations: sources.count) { index in
                read[index] = Document(data: sources[index].data, path: sources[index].path, styles: styles)
            }
        }
        return zip(sources, read).compactMap { source, document in document.map { (source.path, $0) } }
    }

    static func coverPath(of url: URL) -> String? {
        guard let archive = try? Archive(url: url, accessMode: .read) as Archive,
              let containerData = data(at: "META-INF/container.xml", in: archive), let path = packagePath(from: containerData),
              let package = data(at: path, in: archive).flatMap({ Package(data: $0, path: path) }) else { return nil }
        if let named = package.coverPath, archive[named] != nil { return named }
        for path in package.spine {
            guard let page = data(at: path, in: archive),
                  String(decoding: page, as: UTF8.self).range(of: #"<(\w+:)?im(g|age)\b"#, options: [.regularExpression, .caseInsensitive]) != nil,
                  let document = Document(data: page, path: path), document.isPicture else { continue }
            return document.images.first.flatMap { archive[$0] == nil ? nil : $0 }
        }
        return nil
    }

    static func data(at path: String, in archive: Archive) -> Data? {
        archive[path].flatMap { data(of: $0, in: archive) }
    }

    private static func data(of entry: ZIPFoundation.Entry, in archive: Archive) -> Data? {
        guard entry.type == .file, entry.uncompressedSize <= 64 * 1024 * 1024 else { return nil }
        var data = Data()
        do {
            _ = try archive.extract(entry) { data.append($0) }
            return data
        } catch {
            return nil
        }
    }

    private struct Entries {
        private let archive: Archive
        private let byPath: [String: ZIPFoundation.Entry]

        init(_ archive: Archive) {
            self.archive = archive
            byPath = Dictionary(archive.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        }

        init?(url: URL) {
            guard let archive = try? Archive(url: url, accessMode: .read) as Archive else { return nil }
            self.init(archive)
        }

        func contains(_ path: String) -> Bool { byPath[path] != nil }
        func data(at path: String) -> Data? { byPath[path].flatMap { LocalEPUB.data(of: $0, in: archive) } }
    }

    private static func lockedPaths(in entries: Entries) -> Set<String> {
        guard let list = entries.data(at: "META-INF/encryption.xml") else { return [] }
        return Set(XMLElements(data: list).filter { $0.name == "CipherReference" }
            .compactMap { $0.attributes["URI"].flatMap { resolve($0, relativeTo: "") } })
    }

    private static func packagePath(from container: Data) -> String? {
        let elements = XMLElements(data: container)
        return elements.first { $0.name == "rootfile" && $0.attributes["media-type"] == "application/oebps-package+xml" }?
            .attributes["full-path"]
            ?? elements.first { $0.name == "rootfile" }?.attributes["full-path"]
    }

    static func resolve(_ href: String, relativeTo base: String) -> String? {
        var reference = href
        if let cut = reference.firstIndex(where: { $0 == "#" || $0 == "?" }) { reference = String(reference[..<cut]) }
        reference = reference.removingPercentEncoding ?? reference
        guard !reference.isEmpty, !reference.contains("://"), !reference.hasPrefix("data:") else { return nil }
        var parts = reference.hasPrefix("/") ? [] : base.split(separator: "/").dropLast().map(String.init)
        for part in reference.split(separator: "/") {
            switch part {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(String(part))
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }

    private struct Package {
        var title: String?
        var series: String?
        var seriesPosition: Float?
        var creators: [String] = []
        var summary: String?
        var language: String?
        var direction: String?
        var isPrePaginated = false
        var coverPath: String?
        var spine: [String] = []
        var stylesheets: [String] = []
        var navPath: String?
        var ncxPath: String?

        init?(data: Data, path: String) {
            let elements = XMLElements(data: data)
            guard !elements.isEmpty else { return nil }
            var manifest: [String: (path: String, type: String)] = [:]
            var coverID: String?
            var collections: [(id: String?, name: String)] = []
            var refinements: [String: [String: String]] = [:]
            for element in elements {
                switch element.name {
                case "title" where title == nil: title = element.text.nonEmpty
                case "creator": if let name = element.text.nonEmpty { creators.append(name) }
                case "description" where summary == nil: summary = element.text.nonEmpty
                case "language" where language == nil: language = element.text.nonEmpty
                case "meta":
                    if element.attributes["name"] == "cover" { coverID = element.attributes["content"] }
                    if element.attributes["property"] == "rendition:layout", element.text == "pre-paginated" { isPrePaginated = true }
                    if element.attributes["property"] == "belongs-to-collection", let name = element.text.nonEmpty {
                        collections.append((element.attributes["id"], name))
                    }
                    if let target = element.attributes["refines"], let property = element.attributes["property"],
                       let value = element.text.nonEmpty {
                        refinements[String(target.drop { $0 == "#" }), default: [:]][property] = value
                    }
                    switch element.attributes["name"] {
                    case "calibre:series": series = series ?? element.attributes["content"]?.nonEmpty
                    case "calibre:series_index": seriesPosition = seriesPosition ?? element.attributes["content"].flatMap(Float.init)
                    default: break
                    }
                case "item":
                    guard let id = element.attributes["id"], let href = element.attributes["href"],
                          let itemPath = LocalEPUB.resolve(href, relativeTo: path) else { continue }
                    manifest[id] = (itemPath, element.attributes["media-type"] ?? "")
                    let properties = (element.attributes["properties"] ?? "").split(separator: " ")
                    if properties.contains("cover-image") { coverPath = itemPath }
                    if properties.contains("nav") { navPath = itemPath }
                    if element.attributes["media-type"] == "application/x-dtbncx+xml", ncxPath == nil { ncxPath = itemPath }
                case "spine":
                    direction = element.attributes["page-progression-direction"].flatMap { $0 == "default" ? nil : $0 }
                    if let toc = element.attributes["toc"], let item = manifest[toc] { ncxPath = item.path }
                case "itemref":
                    guard element.attributes["linear"] != "no", let id = element.attributes["idref"], let item = manifest[id],
                          item.type.contains("html") || item.type.isEmpty else { continue }
                    spine.append(item.path)
                default: continue
                }
            }
            let collection = collections.first { refinements[$0.id ?? ""]?["collection-type"] != "set" }
            if let collection {
                series = collection.name
                seriesPosition = refinements[collection.id ?? ""]?["group-position"].flatMap(Float.init) ?? seriesPosition
            }
            if coverPath == nil, let coverID, let item = manifest[coverID], item.type.hasPrefix("image/") {
                coverPath = item.path
            }
            stylesheets = manifest.values.filter { $0.type == "text/css" }.map(\.path).sorted()
        }
    }

    private static func contentsTitles(navPath: String?, ncxPath: String?, in archive: Entries) -> [String: String] {
        var entries: [(path: String, title: String)] = []
        if let navPath, let data = archive.data(at: navPath), let html = String(data: data, encoding: .utf8) {
            entries = navEntries(html, base: navPath)
        }
        if entries.isEmpty, let ncxPath, let data = archive.data(at: ncxPath) {
            var label: String?
            for element in XMLElements(data: data) {
                switch element.name {
                case "text": label = element.text.nonEmpty
                case "content":
                    if let label, let src = element.attributes["src"], let path = resolve(src, relativeTo: ncxPath) {
                        entries.append((path, label))
                    }
                    label = nil
                default: continue
                }
            }
        }
        var titles: [String: String] = [:]
        for entry in entries where titles[entry.path] == nil { titles[entry.path] = entry.title }
        return titles
    }

    static func navEntries(_ html: String, base: String) -> [(path: String, title: String)] {
        var toc = Substring(html)
        if let start = html.range(of: #"<nav\b[^>]*\btype\s*=\s*["'][^"']*\btoc\b"#, options: [.regularExpression, .caseInsensitive]) {
            toc = html[start.lowerBound...]
            if let end = toc.range(of: "</nav>", options: .caseInsensitive) { toc = toc[..<end.lowerBound] }
        }
        let link = /<a\b[^>]*?\bhref\s*=\s*["']([^"']+)["'][^>]*>(.*?)<\/a>/.ignoresCase().dotMatchesNewlines()
        return toc.matches(of: link).compactMap { match in
            let title = plainText(fromHTML: String(match.output.2)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !title.isEmpty, let path = resolve(String(match.output.1), relativeTo: base) else { return nil }
            return (path, title)
        }
    }

    static func group(_ spine: [String], titles: [String: String]) -> [(title: String, indices: [Int])] {
        var groups: [(title: String, indices: [Int])] = []
        var leading: [Int] = []
        for (index, path) in spine.enumerated() {
            if let title = titles[path] {
                groups.append((title, groups.isEmpty ? leading + [index] : [index]))
            } else if groups.isEmpty {
                leading.append(index)
            } else {
                groups[groups.count - 1].indices.append(index)
            }
        }
        return groups.count >= 2 ? groups : []
    }

    private struct Document {
        private let reader: HTMLText
        var images: [String] { reader.images }
        var lettersByScale: [Double: Int] { reader.lettersByScale }
        let isPicture: Bool

        init?(data: Data, path: String, styles: CSSFontSizes = .init()) {
            guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
            var reader = HTMLText(base: path, styles: styles)
            reader.read(html)
            self.reader = reader
            isPicture = !reader.images.isEmpty && reader.plainText.unicodeScalars.count(where: HTMLText.isLetter) <= 24
        }

        func markdown(bodyScale: Double) -> String { reader.markdown(bodyScale: bodyScale) }
    }

    static func plainText(fromHTML html: String) -> String {
        var reader = HTMLText(base: "")
        reader.read(html)
        return reader.plainText
    }
}

private struct CSSFontSizes {
    enum Size {
        case relative(Double)
        case absolute(Double)
    }

    private var classes: [String: Size] = [:]

    mutating func add(_ css: String) {
        var text = css
        while let open = text.range(of: "/*") {
            let close = text.range(of: "*/", range: open.upperBound..<text.endIndex)?.upperBound ?? text.endIndex
            text.removeSubrange(open.lowerBound..<close)
        }
        for rule in text.split(separator: "}") {
            guard let brace = rule.lastIndex(of: "{"),
                  let size = Self.size(inDeclarations: rule[rule.index(after: brace)...]) else { continue }
            for selector in rule[..<brace].split(separator: ",") {
                guard let subject = selector.split(whereSeparator: { $0.isWhitespace || ">+~".contains($0) }).last,
                      !subject.contains(":") else { continue }
                for name in subject.split(separator: ".", omittingEmptySubsequences: false).dropFirst() {
                    let className = name.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
                    if !className.isEmpty { classes[String(className)] = size }
                }
            }
        }
    }

    func size(ofClasses names: String) -> Size? {
        names.split(whereSeparator: \.isWhitespace).compactMap { classes[String($0)] }.last
    }

    static func size(inDeclarations declarations: Substring) -> Size? {
        var size: Size?
        for declaration in declarations.split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1)
            guard parts.count == 2,
                  parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "font-size" else { continue }
            size = Self.size(String(parts[1])) ?? size
        }
        return size
    }

    private static let keywords: [String: Size] = [
        "xx-small": .absolute(0.6), "x-small": .absolute(0.75), "small": .absolute(0.89), "medium": .absolute(1),
        "large": .absolute(1.2), "x-large": .absolute(1.5), "xx-large": .absolute(2), "xxx-large": .absolute(3),
        "smaller": .relative(0.83), "larger": .relative(1.2)
    ]

    private static func size(_ value: String) -> Size? {
        let value = value.lowercased().replacingOccurrences(of: "!important", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let keyword = keywords[value] { return keyword }
        let number = value.prefix { $0.isNumber || $0 == "." }
        guard let amount = Double(number), amount > 0 else { return nil }
        return switch value.dropFirst(number.count).trimmingCharacters(in: .whitespaces) {
        case "em": .relative(amount)
        case "%": .relative(amount / 100)
        case "ex": .relative(amount / 2)
        case "rem": .absolute(amount)
        case "pt": .absolute(amount / 12)
        case "px": .absolute(amount / 16)
        default: nil
        }
    }
}

private struct HTMLText {
    private struct Block {
        var text: String
        var level: Int?
        var scale: Double?
        var letters = 0
        var isImage = false
    }

    let base: String
    private var styles: CSSFontSizes
    private(set) var images: [String] = []
    private(set) var lettersByScale: [Double: Int] = [:]
    private var blocks: [Block] = []
    private var paragraph = ""
    private var paragraphScale: Double?
    private var paragraphLetters = 0
    private var headingLevel: Int?
    private var skipping: [String] = []
    private var inlineCSS = ""
    private var open: [(name: String, scale: Double)] = []

    init(base: String, styles: CSSFontSizes = .init()) {
        self.base = base
        self.styles = styles
    }

    func markdown(bodyScale: Double) -> String {
        blocks.map { block in
            if block.isImage { return block.text }
            var level = block.level
            if level == nil, let scale = block.scale, block.letters <= 120, scale >= bodyScale * 1.2 {
                level = scale >= bodyScale * 1.6 ? 2 : 3
            }
            guard let level else { return block.text }
            return String(repeating: "#", count: min(max(level, 2), 4)) + " " + block.text.replacingOccurrences(of: "  \n", with: " ")
        }.joined(separator: "\n\n")
    }

    var plainText: String {
        blocks.filter { !$0.isImage }.map { $0.text.replacingOccurrences(of: "\\", with: "") }
            .joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let skipped: Set<String> = ["head", "script", "style", "rt", "rp", "title", "noscript"]
    private static let blockElements: Set<String> = [
        "p", "div", "section", "article", "aside", "blockquote", "li", "ul", "ol", "tr", "table",
        "h1", "h2", "h3", "h4", "h5", "h6", "header", "footer", "figure", "figcaption", "hr", "body", "pre", "dd", "dt"
    ]
    private static let voidElements: Set<String> = [
        "img", "image", "br", "hr", "meta", "link", "input", "wbr", "col", "area", "source", "base", "embed", "param", "track"
    ]
    private static let linkCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~/"))

    private var scale: Double { open.last?.scale ?? 1 }

    mutating func read(_ html: String) {
        var index = html.startIndex
        while index < html.endIndex {
            guard let open = html[index...].firstIndex(of: "<") else {
                addText(String(html[index...]))
                break
            }
            if open > index { addText(String(html[index..<open])) }
            if html[open...].hasPrefix("<!--") {
                index = html[open...].range(of: "-->")?.upperBound ?? html.endIndex
                continue
            }
            if html[open...].hasPrefix("<![CDATA[") {
                let end = html[open...].range(of: "]]>")
                let start = html.index(open, offsetBy: 9)
                addText(String(html[start..<(end?.lowerBound ?? html.endIndex)]), decode: false)
                index = end?.upperBound ?? html.endIndex
                continue
            }
            guard let close = html[open...].firstIndex(of: ">") else { break }
            handleTag(html[html.index(after: open)..<close])
            index = html.index(after: close)
        }
        flush()
    }

    private mutating func handleTag(_ tag: Substring) {
        guard let first = tag.first, first != "!", first != "?" else { return }
        let isClosing = first == "/"
        let body = isClosing ? tag.dropFirst() : tag
        let rawName = body.prefix { !$0.isWhitespace && $0 != "/" && $0 != ">" }
        let name = (rawName.split(separator: ":").last.map(String.init) ?? "").lowercased()
        let selfClosing = tag.hasSuffix("/")

        if isClosing {
            if let last = skipping.last, last == name {
                skipping.removeLast()
                if name == "style" {
                    styles.add(inlineCSS)
                    inlineCSS = ""
                }
            }
            if skipping.isEmpty { closeElement(name) }
            return
        }
        if Self.skipped.contains(name) {
            if !selfClosing { skipping.append(name) }
            return
        }
        guard skipping.isEmpty else { return }
        let attributes = Self.attributes(in: body.dropFirst(rawName.count))
        switch name {
        case "img":
            if let src = attributes["src"], let path = LocalEPUB.resolve(src, relativeTo: base) { addImage(path) }
        case "image":
            if let href = attributes["href"] ?? attributes["xlink:href"], let path = LocalEPUB.resolve(href, relativeTo: base) {
                addImage(path)
            }
        case "br":
            paragraph += "\u{2028}"
        case "h1", "h2", "h3", "h4", "h5", "h6":
            flush()
            headingLevel = Int(String(name.last!))
        default:
            if Self.blockElements.contains(name) { flush() }
        }
        if selfClosing {
            closeElement(name)
        } else if !Self.voidElements.contains(name) {
            open.append((name, scale(of: name, attributes: attributes)))
        }
    }

    private func scale(of name: String, attributes: [String: String]) -> Double {
        var size = attributes["style"].flatMap { CSSFontSizes.size(inDeclarations: $0[...]) }
            ?? attributes["class"].flatMap { styles.size(ofClasses: $0) }
        if size == nil, name == "big" { size = .relative(1.2) }
        if size == nil, name == "small" { size = .relative(0.83) }
        let inner: Double = switch size {
        case let .relative(factor)?: self.scale * factor
        case let .absolute(factor)?: factor
        case nil: self.scale
        }
        return min(max(inner, 0.1), 10)
    }

    private mutating func closeElement(_ name: String) {
        if let index = open.lastIndex(where: { $0.name == name }) { open.removeSubrange(index...) }
        switch name {
        case "h1", "h2", "h3", "h4", "h5", "h6":
            flush()
            headingLevel = nil
        default:
            if Self.blockElements.contains(name) { flush() }
        }
    }

    private mutating func addImage(_ path: String) {
        images.append(path)
        guard let link = path.addingPercentEncoding(withAllowedCharacters: Self.linkCharacters) else { return }
        flush()
        blocks.append(Block(text: "![](\(LocalEPUB.imageLinkPrefix)\(link))", isImage: true))
    }

    private mutating func addText(_ text: String, decode: Bool = true) {
        if skipping.last == "style" {
            inlineCSS += text
            return
        }
        guard skipping.isEmpty else { return }
        let text = decode ? Self.decodeEntities(text) : text
        paragraph += text
        let letters = text.unicodeScalars.count(where: Self.isLetter)
        guard letters > 0 else { return }
        let size = (self.scale * 100).rounded() / 100
        paragraphLetters += letters
        paragraphScale = min(paragraphScale ?? size, size)
        lettersByScale[size, default: 0] += letters
    }

    private mutating func flush() {
        let lines = paragraph
            .split(separator: "\u{2028}", omittingEmptySubsequences: false)
            .map { line in
                line.split(whereSeparator: { $0.isWhitespace && $0 != "\u{3000}" }).joined(separator: " ")
                    .trimmingCharacters(in: .whitespaces)
            }
        let block = Block(text: lines.map(Self.escapeMarkdown).joined(separator: "  \n")
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                          level: headingLevel, scale: paragraphScale, letters: paragraphLetters)
        paragraph = ""
        paragraphScale = nil
        paragraphLetters = 0
        if !block.text.isEmpty { blocks.append(block) }
    }

    static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z", "0"..."9": true
        default: !scalar.isASCII && CharacterSet.alphanumerics.contains(scalar)
        }
    }

    private static func attributes(in text: Substring) -> [String: String] {
        var result: [String: String] = [:]
        var index = text.startIndex
        while index < text.endIndex {
            while index < text.endIndex, text[index].isWhitespace || text[index] == "/" { index = text.index(after: index) }
            let nameStart = index
            while index < text.endIndex, !text[index].isWhitespace, text[index] != "=", text[index] != "/" {
                index = text.index(after: index)
            }
            let name = text[nameStart..<index].lowercased()
            guard !name.isEmpty else { break }
            while index < text.endIndex, text[index].isWhitespace { index = text.index(after: index) }
            guard index < text.endIndex, text[index] == "=" else { result[name] = ""; continue }
            index = text.index(after: index)
            while index < text.endIndex, text[index].isWhitespace { index = text.index(after: index) }
            guard index < text.endIndex else { break }
            let value: Substring
            if text[index] == "\"" || text[index] == "'" {
                let quote = text[index]
                let start = text.index(after: index)
                let end = text[start...].firstIndex(of: quote) ?? text.endIndex
                value = text[start..<end]
                index = end < text.endIndex ? text.index(after: end) : end
            } else {
                let start = index
                while index < text.endIndex, !text[index].isWhitespace { index = text.index(after: index) }
                value = text[start..<index]
            }
            result[name] = decodeEntities(String(value))
        }
        return result
    }

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}", "mdash": "—", "ndash": "–",
        "hellip": "…", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "copy": "©", "reg": "®", "trade": "™",
        "middot": "·", "bull": "•", "laquo": "«", "raquo": "»", "shy": "", "zwj": "\u{200D}", "zwnj": "\u{200C}",
        "thinsp": "\u{2009}", "ensp": "\u{2002}", "emsp": "\u{2003}", "times": "×", "deg": "°"
    ]

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            guard character == "&",
                  let semicolon = text[index...].prefix(12).firstIndex(of: ";") else {
                result.append(character)
                index = text.index(after: index)
                continue
            }
            let name = text[text.index(after: index)..<semicolon]
            var replacement: String?
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                replacement = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else if name.hasPrefix("#") {
                replacement = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else {
                replacement = namedEntities[String(name)]
            }
            if let replacement {
                result += replacement
                index = text.index(after: semicolon)
            } else {
                result.append(character)
                index = text.index(after: index)
            }
        }
        return result
    }

    private static let markdownPunctuation = "\\`*_[]<>#|~"

    static func escapeMarkdown(_ line: String) -> String {
        var escaped = line
        if line.utf8.contains(where: markdownPunctuation.utf8.contains) {
            escaped = ""
            for character in line {
                if markdownPunctuation.contains(character) { escaped.append("\\") }
                escaped.append(character)
            }
        }
        if let first = escaped.first, first == "-" || first == "+" {
            escaped.insert("\\", at: escaped.startIndex)
        } else if let dot = escaped.firstIndex(where: { !$0.isNumber }), dot != escaped.startIndex,
                  escaped[dot] == "." || escaped[dot] == ")" {
            escaped.insert("\\", at: dot)
        }
        return escaped
    }
}

private struct XMLElements: Sequence {
    struct Element {
        let name: String
        let attributes: [String: String]
        var text: String
    }

    private let elements: [Element]

    init(data: Data) {
        let collector = Collector()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = collector
        parser.parse()
        elements = collector.elements
    }

    var isEmpty: Bool { elements.isEmpty }

    func makeIterator() -> IndexingIterator<[Element]> { elements.makeIterator() }

    private final class Collector: NSObject, XMLParserDelegate {
        var elements: [Element] = []
        private var open: [Int] = []

        func parser(_: XMLParser, didStartElement elementName: String, namespaceURI _: String?,
                    qualifiedName _: String?, attributes attributeDict: [String: String]) {
            var attributes: [String: String] = [:]
            for (key, value) in attributeDict {
                attributes[key.split(separator: ":").last.map(String.init) ?? key] = value
            }
            open.append(elements.count)
            elements.append(Element(name: elementName, attributes: attributes, text: ""))
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if let index = open.popLast() {
                elements[index].text = elements[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if let index = open.last { elements[index].text += string }
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if let index = open.last { elements[index].text += String(decoding: CDATABlock, as: UTF8.self) }
        }
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
