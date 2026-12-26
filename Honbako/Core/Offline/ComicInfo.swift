import Foundation
import HonbakoKit
import ZIPFoundation

struct ComicInfo: Hashable {
    static let fileName = "ComicInfo.xml"

    enum Direction: String, Hashable {
        case unknown = "Unknown", no = "No", yes = "Yes", yesAndRightToLeft = "YesAndRightToLeft"
    }

    enum Audience: String, Hashable {
        case unknown = "Unknown"
        case everyone = "Everyone"
        case ma15 = "MA15+"
        case r18 = "R18+"
    }

    var title, series, number: String?, count, volume: Int?, summary, notes: String?, year, month, day: Int?
    var writer, penciller, translator, genre, tags, web, languageIso: String?, manga: Direction?, ageRating: Audience?

    private struct Identity: Codable {
        var sourceKey, mangaKey, chapterKey: String?
    }

    private static let identityMark = "!HONBAKODATA"

    private static let elements: [Element] = [
        .text("Title", \.title), .text("Series", \.series), .text("Number", \.number),
        .integer("Count", \.count), .integer("Volume", \.volume),
        .text("Summary", \.summary), .text("Notes", \.notes),
        .integer("Year", \.year), .integer("Month", \.month), .integer("Day", \.day),
        .text("Writer", \.writer), .text("Penciller", \.penciller), .text("Translator", \.translator),
        .text("Genre", \.genre), .text("Tags", \.tags), .text("Web", \.web), .text("LanguageISO", \.languageIso),
        .choice("Manga", \.manga), .choice("AgeRating", \.ageRating)
    ]

    private struct Element {
        let name: String
        let text: (ComicInfo) -> String?
        let read: (String, inout ComicInfo) -> Void

        static func text(_ name: String, _ property: WritableKeyPath<ComicInfo, String?>) -> Element {
            Element(name: name, text: { $0[keyPath: property] }, read: { $1[keyPath: property] = $0 })
        }

        static func integer(_ name: String, _ property: WritableKeyPath<ComicInfo, Int?>) -> Element {
            Element(name: name, text: { $0[keyPath: property].map(String.init) }, read: { $1[keyPath: property] = Int($0) })
        }

        static func choice<Choice: RawRepresentable<String>>(
            _ name: String, _ property: WritableKeyPath<ComicInfo, Choice?>
        ) -> Element {
            Element(name: name, text: { $0[keyPath: property]?.rawValue }, read: { $1[keyPath: property] = Choice(rawValue: $0) })
        }
    }

    init(title: String? = nil, series: String? = nil, number: String? = nil, count: Int? = nil, volume: Int? = nil,
         summary: String? = nil, notes: String? = nil, year: Int? = nil, month: Int? = nil, day: Int? = nil,
         writer: String? = nil, penciller: String? = nil, translator: String? = nil, genre: String? = nil, tags: String? = nil,
         web: String? = nil, languageIso: String? = nil, manga: Direction? = nil, ageRating: Audience? = nil) {
        (self.title, self.series, self.number, self.count, self.volume) = (title, series, number, count, volume)
        (self.summary, self.notes, self.year, self.month, self.day) = (summary, notes, year, month, day)
        (self.writer, self.penciller, self.translator, self.genre, self.tags) = (writer, penciller, translator, genre, tags)
        (self.web, self.languageIso, self.manga, self.ageRating) = (web, languageIso, manga, ageRating)
    }

    init?(xml: Data) {
        let reader = XMLParser(data: xml), fields = Fields()
        reader.delegate = fields
        reader.shouldResolveExternalEntities = false
        guard reader.parse() else { return nil }
        self.init()
        for element in Self.elements {
            if let value = fields.found[element.name] { element.read(value, &self) }
        }
    }

    init?(folder: URL) {
        guard let xml = try? Data(contentsOf: folder.appendingPathComponent(Self.fileName)) else { return nil }
        self.init(xml: xml)
    }

    init?(archive: Archive) {
        guard let entry = archive.first(where: { $0.type == .file && $0.path.hasSuffix(Self.fileName) }) else { return nil }
        var xml = Data()
        guard (try? archive.extract(entry) { xml.append($0) }) != nil else { return nil }
        self.init(xml: xml)
    }

    var xml: String {
        let lines = Self.elements.compactMap { element -> String? in
            guard let value = element.text(self), !value.isEmpty else { return nil }
            return "  <\(element.name)>\(Self.escaped(value))</\(element.name)>"
        }
        return ([#"<?xml version="1.0" encoding="UTF-8"?>"#, "<ComicInfo>"] + lines + ["</ComicInfo>"]).joined(separator: "\n")
    }

    func write(to folder: URL) {
        do { try Data(xml.utf8).write(to: folder.appendingPathComponent(Self.fileName), options: .atomic) } catch {
            AppLog.problem("A chapter's details weren't written: \(error)")
        }
    }

    private static func escaped(_ value: String) -> String {
        [("&", "&amp;"), ("<", "&lt;"), (">", "&gt;"), ("\"", "&quot;"), ("'", "&apos;")].reduce(value) { text, entity in
            text.replacingOccurrences(of: entity.0, with: entity.1)
        }
    }

    init(_ manga: HonbakoKit.Manga, _ chapter: HonbakoKit.Chapter) {
        self.init()
        let dates = chapter.dateUploaded.map { Calendar.current.dateComponents([.year, .month, .day], from: $0) }
        let identity = Identity(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
        let notes = (try? JSONEncoder().encode(identity)).map { Self.identityMark + String(decoding: $0, as: UTF8.self) }
        let direction: Direction? = switch manga.viewer {
        case .unknown: nil
        case .rightToLeft: .yesAndRightToLeft
        case .leftToRight, .vertical, .webtoon: .no
        }
        let rating: Audience? = switch manga.contentRating {
        case .safe: .everyone
        case .suggestive: .ma15
        case .nsfw: .r18
        case .unknown: nil
        }
        func listed(_ names: [String]?) -> String? { names?.joined(separator: ", ") }
        (series, summary, web) = (manga.title, manga.description, manga.url?.absoluteString)
        (writer, penciller, tags) = (listed(manga.authors), listed(manga.artists), listed(manga.tags))
        (self.manga, ageRating) = (direction, rating)
        (title, languageIso, translator) = (chapter.title, chapter.language, listed(chapter.scanlators))
        number = chapter.chapterNumber.map { String($0) }
        volume = chapter.volumeNumber.flatMap { Int(exactly: $0.rounded(.down)) }
        (year, month, day) = (dates?.year, dates?.month, dates?.day)
        self.notes = notes
    }

    private var identity: Identity? {
        guard let notes, let mark = notes.prefixMatch(of: /![A-Z]+DATA/) else { return nil }
        return try? JSONDecoder().decode(Identity.self, from: Data(notes[mark.range.upperBound...].utf8))
    }

    var book: HonbakoKit.Manga? {
        guard let identity, let source = identity.sourceKey, let key = identity.mangaKey else { return nil }
        return filling(HonbakoKit.Manga(sourceKey: source, key: key, title: ""))
    }

    var chapter: HonbakoKit.Chapter? { identity?.chapterKey.map { filling(HonbakoKit.Chapter(key: $0)) } }

    func filling(_ value: HonbakoKit.Manga) -> HonbakoKit.Manga {
        var result = value
        result.title = series ?? result.title
        result.description = summary ?? result.description
        result.artists = Self.list(penciller) ?? result.artists
        result.authors = Self.list(writer) ?? result.authors
        result.url = webURL ?? result.url
        let genres = (Self.list(genre) ?? []) + (Self.list(tags) ?? [])
        if !genres.isEmpty { result.tags = genres }
        switch manga {
        case .yesAndRightToLeft: result.viewer = .rightToLeft
        case .no: result.viewer = .leftToRight
        default: break
        }
        switch ageRating {
        case .everyone: result.contentRating = .safe
        case .ma15: result.contentRating = .suggestive
        case .r18: result.contentRating = .nsfw
        default: break
        }
        return result
    }

    func filling(_ value: HonbakoKit.Chapter) -> HonbakoKit.Chapter {
        var result = value
        result.title = title ?? result.title
        result.chapterNumber = number.flatMap(Float.init) ?? result.chapterNumber
        result.volumeNumber = volume.map(Float.init) ?? result.volumeNumber
        if let year, let month, let day {
            result.dateUploaded = Calendar.current.date(from: DateComponents(year: year, month: month, day: day)) ?? result.dateUploaded
        }
        result.scanlators = Self.list(translator) ?? result.scanlators
        result.url = webURL ?? result.url
        result.language = languageIso ?? result.language
        return result
    }

    private var webURL: URL? {
        web?.split(separator: " ").lazy.compactMap { URL(string: String($0)) }.first
    }

    private static func list(_ value: String?) -> [String]? {
        guard let value else { return nil }
        let entries = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return entries.isEmpty ? nil : entries
    }

    private final class Fields: NSObject, XMLParserDelegate {
        private(set) var found: [String: String] = [:]
        private var path: [String] = []
        private var text = ""

        func parser(_: XMLParser, didStartElement name: String, namespaceURI _: String?, qualifiedName _: String?,
                    attributes _: [String: String]) {
            path.append(name)
            if path.count == 2 { text = "" }
        }

        func parser(_: XMLParser, foundCharacters more: String) { if path.count == 2 { text += more } }

        func parser(_: XMLParser, foundCDATA more: Data) { if path.count == 2 { text += String(decoding: more, as: UTF8.self) } }

        func parser(_: XMLParser, didEndElement name: String, namespaceURI _: String?, qualifiedName _: String?) {
            defer { path.removeLast() }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if path.count == 2, !value.isEmpty { found[name] = value }
        }
    }
}
