@testable import Honbako
import HonbakoKit
import Foundation
import Testing

@Suite(.serialized)
struct HonbakoSuwayomiExtensionSourceTests {
    private static let server = "suwayomi.home-mac"

    private func info(_ id: String, _ name: String, lang: String, package: String?, nsfw: Bool = false) -> SuwayomiExtensionSourceInfo {
        .init(id: id, name: name, displayName: "\(name) (\(lang.uppercased()))", lang: lang, isNsfw: nsfw, packageLang: package)
    }

    @Test("Each server source becomes its own Honbako source, keyed under its server")
    func sourcesFromCache() throws {
        let defaults = try #require(UserDefaults(suiteName: "HonbakoSuwayomiExtensionSourceTests"))
        defer { defaults.removePersistentDomain(forName: "HonbakoSuwayomiExtensionSourceTests") }
        let infos = [info("1234567890123456789", "Example Scans", lang: "fr", package: "fr", nsfw: true),
                     info("8", "Example Comics", lang: "all", package: "all")]
        SuwayomiExtensionSources.store(infos, server: Self.server, defaults: defaults)
        #expect(SuwayomiExtensionSources.cached(server: Self.server, defaults: defaults) == infos)

        let sources = SuwayomiExtensionSources.cached(server: Self.server, defaults: defaults).map { HonbakoKit.Source.suwayomiExtension(server: Self.server, info: $0) }
        #expect(sources.map(\.key) == ["suwayomi.home-mac.src.1234567890123456789", "suwayomi.home-mac.src.8"])
        #expect(sources.map(\.name) == ["Example Scans (FR)", "Example Comics (ALL)"])
        #expect(sources.map(\.languages) == [["fr"], ["multi"]])
        #expect(sources[0].contentRating == .containsNsfw)
        #expect(sources.allSatisfy { SuwayomiExtensionSources.isExtensionKey($0.key) })
        #expect(!SuwayomiExtensionSources.isExtensionKey(Self.server))

        SuwayomiExtensionSources.store([], server: Self.server, defaults: defaults)
        #expect(SuwayomiExtensionSources.cached(server: Self.server, defaults: defaults).isEmpty)
    }

    @Test("Uninstalling a server's source takes it off this device and keeps it off when the server's list returns")
    func removingSources() async throws {
        let server = "suwayomi.removal-test"
        let defaults = UserDefaults.standard
        defer {
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(server + ".") { defaults.removeObject(forKey: key) }
        }
        let infos = [info("5104384223103778991", "AnimeSama", lang: "fr", package: "fr"),
                     info("8647761747185981431", "Lelmanga", lang: "fr", package: "fr")]
        SuwayomiExtensionSources.store(infos, server: server)
        let key = SuwayomiExtensionSources.key(server: server, sourceID: "5104384223103778991")
        #expect(SuwayomiExtensionSources.parts(of: key)?.server == server)
        #expect(SuwayomiExtensionSources.parts(of: key)?.sourceID == "5104384223103778991")
        #expect(SuwayomiExtensionSources.parts(of: server) == nil)

        await SourceList.shared.remove(key)
        #expect(SuwayomiExtensionSources.cached(server: server).map(\.id) == ["8647761747185981431"])
        #expect(SuwayomiExtensionSources.removed(server: server) == ["5104384223103778991"])

        SuwayomiExtensionSources.store(infos, server: server)
        #expect(SuwayomiExtensionSources.cached(server: server).map(\.id) == ["8647761747185981431"])
    }

    @Test("A many-language package keeps English, device languages and languages with their own package")
    func visibleLanguages() {
        let infos = [
            info("1", "Example Comics", lang: "zh-Hant", package: "all"),
            info("2", "Example Comics", lang: "fr", package: "all"),
            info("3", "Example Comics", lang: "en", package: "all"),
            info("4", "Example Comics", lang: "de", package: "all"),
            info("5", "Mangakawaii", lang: "fr", package: "fr"),
            info("6", "Tachidesk Test", lang: "th", package: "th")
        ]
        let visible = SuwayomiExtensionSources.visible(infos, preferredLanguages: ["de-DE"])
        #expect(Set(visible.map(\.id)) == ["2", "3", "4", "5", "6"])
        #expect(visible.map(\.displayName) == visible.map(\.displayName).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    @Test("Browsed results are books of the extension source with covers on the server")
    func browsedBook() throws {
        let said = try #require(JSON(Data(#"{"id":70,"title":"Surviving the Game as a Barbarian","thumbnailUrl":"/api/v1/manga/70/thumbnail","author":null,"artist":null,"url":"/fr/fantasy/x/list?title_no=1","realUrl":null}"#.utf8)))
        let base = try #require(URL(string: "http://192.168.0.9:4567/"))
        let key = SuwayomiExtensionSources.key(server: Self.server, sourceID: "9")
        let manga = try #require(SuwayomiAnswers.book(said, of: key, at: base))
        #expect(manga.sourceKey == key)
        #expect(manga.key == "70")
        #expect(manga.cover == "http://192.168.0.9:4567/api/v1/manga/70/thumbnail")
    }

    @Test("An extension failure shows the server's message, not a decoding error")
    func errorMessages() {
        let cloudflare = Data("{\"data\":{\"fetchSourceManga\":null},\"errors\":[{\"message\":\"Exception while fetching data (/fetchSourceManga) : Cloudflare bypass currently disabled\r\n\r\njava.io.IOException: Cloudflare bypass currently disabled\n\tat fixture.b.b.a(Unknown Source)\"}]}".utf8)
        #expect(SuwayomiAnswer(cloudflare).refusal?.contains("security check blocked your server") == true)

        let escaped = Data(#"{"data":null,"errors":[{"message":"Exception while fetching data (/fetchChapters) : HTTP error 404\r\n\tat x"}]}"#.utf8)
        #expect(SuwayomiAnswer(escaped).refusal == "HTTP error 404")
        #expect(SuwayomiAnswer(Data(#"{"data":{"sources":{"nodes":[]}}}"#.utf8)).refusal == nil)
    }

    @Test("Extension repository links are recognized in each published form")
    func recognizesExtensionRepositories() throws {
        let url = try #require(URL(string: "https://raw.githubusercontent.com/example-org/extensions/repo/index.min.json"))
        let index = Data(#"[{"name":"Tachiyomi: Example","pkg":"eu.kanade.tachiyomi.extension.all.example","apk":"tachiyomi-all.example-v1.4.200.apk","lang":"all"}]"#.utf8)
        let repo = Data(#"{"index_v2":"https://github.com/example-org/extensions/raw/repo/index.pb","meta":{"name":"Example Repository","signingKeyFingerprint":"9add"}}"#.utf8)
        let otherList = Data(#"{"name":"Community","sources":[{"id":"en.example","name":"Example Catalog","version":1}]}"#.utf8)
        #expect(SuwayomiExtensionStore.isExtensionRepository(url: url, data: index))
        #expect(SuwayomiExtensionStore.isExtensionRepository(url: url.deletingLastPathComponent().appendingPathComponent("repo.json"), data: repo))
        #expect(SuwayomiExtensionStore.isExtensionRepository(url: try #require(URL(string: "https://example.com/repo/index.pb")), data: nil))
        #expect(!SuwayomiExtensionStore.isExtensionRepository(url: url, data: otherList))
        #expect(!SuwayomiExtensionStore.isExtensionRepository(url: url, data: Data("<html>".utf8)))

        let stored = try #require(URL(string: "https://github.com/example-org/extensions/raw/repo/index.pb"))
        #expect(SuwayomiExtensionStore.repositoryIdentity(url) == SuwayomiExtensionStore.repositoryIdentity(stored))
        let other = try #require(URL(string: "https://raw.githubusercontent.com/another-org/extensions/refs/heads/main/index.pb"))
        #expect(SuwayomiExtensionStore.repositoryIdentity(url) != SuwayomiExtensionStore.repositoryIdentity(other))
    }

    @Test("A live server's extension can be searched and read", .enabled(if: ProcessInfo.processInfo.environment["HONBAKO_LIVE_SUWAYOMI"] != nil))
    func liveServer() async throws {
        let address = try #require(ProcessInfo.processInfo.environment["HONBAKO_LIVE_SUWAYOMI"])
        let server = "suwayomi.live-test"
        UserDefaults.standard.set(address, forKey: "\(server).server")
        defer { UserDefaults.standard.removeObject(forKey: "\(server).server") }

        let infos = try await SuwayomiExtensionSources.fetch(server: server)
        let catalog = try #require(infos.first)
        let source = HonbakoKit.Source.suwayomiExtension(server: server, info: catalog)
        let popular = try await source.provider.searchBooks(query: nil, page: 1, filters: [])
        let book = try #require(popular.entries.first)
        let updated = try await source.provider.refreshBook(manga: book, needsDetails: true, needsChapters: true)
        let chapters = try #require(updated.chapters)
        #expect(chapters.count > 1)
        #expect((chapters.first?.chapterNumber ?? 0) > (chapters.last?.chapterNumber ?? 0))
        let pages = try await source.provider.loadPages(manga: updated, chapter: try #require(chapters.last))
        #expect(!pages.isEmpty)

    }
}
