@testable import Honbako
import Foundation
import HonbakoKit
import Testing

@Suite(.serialized)
struct HonbakoSourceConfigContractTests {
    private static func utf8(_ string: String) -> [UInt8] { Array(string.utf8) }
    private static func join(_ parts: [UInt8]...) -> [UInt8] { parts.flatMap { $0 } }

    @Test("The reader's files are a single tag byte")
    func tagOnlyConfigurations() {
        #expect(SavedSource.files.bytes == Data([2]))
    }

    @Test("Server configurations are tag, then key, name and server as LEB128-length-prefixed UTF-8")
    func serverConfigurationBytes() {
        let value = (key: "komga.home", name: "Home", server: "http://h/")
        let body = Self.join([10], Self.utf8("komga.home"), [4], Self.utf8("Home"), [9], Self.utf8("http://h/"))
        #expect(SavedSource(kind: .komga, key: value.key, name: value.name, address: value.server).bytes == Data(Self.join([1], body)))
        #expect(SavedSource(kind: .kavita, key: value.key, name: value.name, address: value.server).bytes == Data(Self.join([3], body)))
        #expect(SavedSource(kind: .suwayomi, key: value.key, name: value.name, address: value.server).bytes == Data(Self.join([4], body)))
    }

    @Test("Empty strings encode as a zero length byte")
    func emptyStrings() {
        let value = (key: "", name: "", server: "")
        #expect(SavedSource(kind: .komga, key: value.key, name: value.name, address: value.server).bytes == Data([1, 0, 0, 0]))
    }

    @Test("String lengths are UTF-8 byte counts, not character counts")
    func utf8ByteLengths() {
        let value = (key: "k", name: "本棚", server: "é")
        #expect(SavedSource(kind: .kavita, key: value.key, name: value.name, address: value.server).bytes == Data([3, 1, 0x6B, 6, 0xE6, 0x9C, 0xAC, 0xE6, 0xA3, 0x9A, 2, 0xC3, 0xA9]))
    }

    @Test("Lengths past 127 use multi-byte LEB128", arguments: [
        (127, [0x7F]),
        (128, [0x80, 0x01]),
        (255, [0xFF, 0x01]),
        (300, [0xAC, 0x02]),
        (16_383, [0xFF, 0x7F]),
        (16_384, [0x80, 0x80, 0x01]),
    ] as [(Int, [UInt8])])
    func leb128Lengths(length: Int, prefix: [UInt8]) throws {
        let server = String(repeating: "s", count: length)
        let config = SavedSource(kind: .suwayomi, key: "a", name: "b", address: server)
        let bytes = config.bytes
        #expect(bytes == Data(Self.join([4, 1, 0x61, 1, 0x62], prefix, Self.utf8(server))))
        let decoded = try #require(SavedSource(bytes))
        #expect(decoded.kind == .suwayomi)
        #expect(decoded.key == "a" && decoded.name == "b" && decoded.address == server)
    }

    @Test("Every known tag decodes back to its kind and values")
    func decodesKnownTags() throws {
        #expect(SavedSource(Data([0])) == nil, "a kind that is gone")
        #expect(SavedSource(Data([2])) == .files)
        let body = Self.join([3], Self.utf8("k.x"), [1], Self.utf8("N"), [2], Self.utf8("u/"))
        let komga = try #require(SavedSource(Data(Self.join([1], body))))
        #expect(komga.kind == .komga, "tag 1")
        let kavita = try #require(SavedSource(Data(Self.join([3], body))))
        #expect(kavita.kind == .kavita, "tag 3")
        let suwayomi = try #require(SavedSource(Data(Self.join([4], body))))
        #expect(suwayomi.kind == .suwayomi, "tag 4")
        for value in [komga, kavita, suwayomi] {
            #expect(value.key == "k.x")
            #expect(value.name == "N")
            #expect(value.address == "u/")
        }
    }

    @Test("Unknown tags, including the retired tag 5, throw", arguments: [5, 6, 7, 127, 255] as [UInt8])
    func unknownTagsThrow(tag: UInt8) {
        #expect(SavedSource(Data([tag])) == nil)
        #expect(SavedSource(Data([tag, 1, 0x61, 1, 0x62, 1, 0x63])) == nil)
    }

    @Test("Empty, truncated or malformed data throws")
    func malformedDataThrows() {
        #expect(SavedSource(Data()) == nil)
        #expect(SavedSource(Data([1])) == nil)
        #expect(SavedSource(Data([1, 5, 0x61])) == nil)
        #expect(SavedSource(Data([3, 0x80])) == nil)
        #expect(SavedSource(Data([4, 1, 0x61, 1, 0x62])) == nil)
        #expect(SavedSource(Data(Self.join([1], [UInt8](repeating: 0xFF, count: 11), [0x01]))) == nil)
    }

    @Test("Bytes after a complete configuration are ignored")
    func trailingBytesIgnored() throws {
        #expect(SavedSource(Data([2, 9, 9, 9])) == .files)
        #expect(SavedSource(Data([0, 1])) == nil, "a kind that is gone")
        let value = try #require(SavedSource(Data([1, 1, 0x61, 1, 0x62, 1, 0x63, 0xFF, 0xFF])))
        #expect(value.kind == .komga)
        #expect(value.key == "a" && value.name == "b" && value.address == "c")
    }

    @Test("A string that is not valid UTF-8 decodes as empty rather than failing")
    func invalidUTF8DecodesEmpty() throws {
        let value = try #require(SavedSource(Data([1, 1, 0xFF, 1, 0x62, 1, 0x63])))
        #expect(value.kind == .komga)
        #expect(value.key == "")
        #expect(value.name == "b")
    }

    @Test("Each kind opens as its own connector, with the saved key and name")
    func opening() {
        #expect(SavedSource.files.open().key == "local")
        #expect(SavedSource.files.open().provider is FilesSource)
        func open(_ kind: SavedSource.Kind) -> HonbakoKit.Source {
            SavedSource(kind: kind, key: "kavita.shelf", name: "Shelf", address: "https://kavita.example.test").open()
        }
        for kind in [SavedSource.Kind.komga, .kavita, .suwayomi] {
            #expect(open(kind).key == "kavita.shelf")
            #expect(open(kind).name == "Shelf")
        }
        #expect(open(.komga).provider is KomgaSource)
        #expect(open(.kavita).provider is KavitaSource)
        #expect(open(.suwayomi).provider is SuwayomiSource)
    }

    @Test("The local source has key \"local\" and a fixed description")
    func localSourceDescription() {
        #expect(FilesSource.key == "local")
        let source = FilesSource.open()
        #expect(source.key == "local")
        #expect(source.name == NSLocalizedString("general.myFiles"))
        #expect(source.version == 1)
        #expect(source.languages == ["multi"])
        #expect(source.urls.isEmpty)
        #expect(source.contentRating == .safe)
        #expect(source.fixedFilters.isEmpty)
        #expect(source.provider is FilesSource)
        #expect(source.provider.offersListings)
    }

    @Test("Normalisation keeps only the lowercased base language", arguments: [
        ("en", "en"), ("EN", "en"), ("en-US", "en"), ("en_GB", "en"), ("pt-BR", "pt"), ("pt_BR", "pt"),
        ("zh-Hans", "zh"), ("zh-Hant-TW", "zh"), ("ja", "ja"), ("ja-JP", "ja"), ("ko", "ko"),
        ("multi", "multi"), ("MULTI", "multi"), ("Multi", "multi"),
    ])
    func normalisation(code: String, expected: String) {
        #expect(SourceLanguage.normalized(code) == expected)
    }

    @Test("The primary code is the only language, or multi for none or several")
    func codeShown() {
        #expect(SourceLanguage.multi == "multi")
        #expect(SourceLanguage.codeShown(for: ["ja"]) == "ja")
        #expect(SourceLanguage.codeShown(for: ["en-US"]) == "en-US")
        #expect(SourceLanguage.codeShown(for: []) == "multi")
        #expect(SourceLanguage.codeShown(for: ["en", "ja"]) == "multi")
    }

    @Test("Display names: multi is localised, other codes use the current locale")
    func displayNames() {
        #expect(SourceLanguage.displayName(for: "multi") == NSLocalizedString("general.severalLanguages"))
        #expect(SourceLanguage.displayName(for: "MULTI") == NSLocalizedString("general.severalLanguages"))
        for code in ["en", "ja", "zh-Hans", "pt-BR", "ko"] {
            #expect(SourceLanguage.displayName(for: code) == Locale.current.localizedString(forIdentifier: code))
        }
    }

    @Test("Comparison puts multi first, treats regional variants as equal and otherwise orders by display name")
    func comparison() {
        #expect(SourceLanguage.order("multi", "en") == .orderedAscending)
        #expect(SourceLanguage.order("en", "multi") == .orderedDescending)
        #expect(SourceLanguage.order("MULTI", "multi") == .orderedSame)
        #expect(SourceLanguage.order("en", "en-US") == .orderedSame)
        #expect(SourceLanguage.order("EN", "en") == .orderedSame)
        #expect(SourceLanguage.order("zh-Hans", "zh-Hant") == .orderedSame)
        let ja = SourceLanguage.displayName(for: "ja")
        let de = SourceLanguage.displayName(for: "de")
        let expected = de.localizedCaseInsensitiveCompare(ja)
        #expect(SourceLanguage.order("de", "ja") == expected)
        #expect(SourceLanguage.order("ja", "de") == (expected == .orderedAscending ? .orderedDescending : .orderedAscending))
        #expect(SourceLanguage.order(["en", "ja"], ["de"]) == .orderedAscending)
        #expect(SourceLanguage.order([], ["multi"]) == .orderedSame)
        #expect(SourceLanguage.order(["ja"], ["ja-JP"]) == .orderedSame)
    }

    @Test("Suwayomi server keys are suwayomi.* keys that are not extension (.src.) keys", arguments: [
        ("suwayomi.home", true),
        ("suwayomi.home-1", true),
        ("suwayomi.home.src.123", false),
        ("suwayomi.home.src.0", false),
        ("suwayomi", false),
        ("suwayomihome", false),
        ("komga.home", false),
        ("kavita.suwayomi", false),
        ("local", false),
    ])
    func suwayomiServerKeys(key: String, expected: Bool) {
        #expect(SourceKey.isSuwayomiServer(key) == expected)
    }

    @Test("normalized is canonical composition")
    func normalizedIsNFC() {
        let decomposed = "Cafe\u{301}"
        #expect(Array(decomposed.normalized.unicodeScalars) == Array("Caf\u{E9}".unicodeScalars))
        #expect(Array("\u{30AB}\u{3099}".normalized.unicodeScalars) == ["\u{30AC}"])
    }

    @Test("Local file types and their localised names")
    func localFileTypes() {
        #expect(BookFile.Kind.cbz.name == NSLocalizedString("import.kind.cbz"))
        #expect(BookFile.Kind.zip.name == NSLocalizedString("import.kind.zip"))
        #expect(BookFile.Kind.epub.name == NSLocalizedString("import.kind.epub"))
    }

    @Test("The user agent comes from WebKit and is cached")
    func userAgent() async throws {
        let first = try #require(await UserAgentProvider.shared.getUserAgent())
        #expect(first.hasPrefix("Mozilla/5.0"))
        let second = await UserAgentProvider.shared.getUserAgent()
        #expect(second == first)
    }

    @Test("The user agent is kept between launches and read again after a system update")
    func keptUserAgent() async throws {
        let suite = "Honbako.UserAgent.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let web = FakeWebKit()
        func launch(_ system: String) -> UserAgentProvider {
            UserAgentProvider(defaults: defaults, system: system, read: { await web.read() })
        }
        #expect(await launch("27.1").getUserAgent() == nil, "WebKit had no answer")
        #expect(await launch("27.1").getUserAgent() == "agent 2", "Which is not kept")
        #expect(await launch("27.1").getUserAgent() == "agent 2", "This one is: no web view is started")
        #expect(await launch("27.2").getUserAgent() == "agent 3")
        #expect(await web.count == 3)
    }

    private actor FakeWebKit {
        var count = 0
        func read() -> String? { count += 1; return count == 1 ? nil : "agent \(count)" }
    }
}
