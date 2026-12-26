import Foundation
import Testing
@testable import HonbakoKit

struct WireFormatTests {
    private static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("HonbakoTests/Fixtures/WireFormat")

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: Self.fixtures.appendingPathComponent(name))
    }

    private func jsonObject(_ data: Data) throws -> Any {
        try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    private func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    private static let fullChapter = Chapter(
        key: "ch-1",
        volumeNumber: 2,
        chapterNumber: 1.5,
        title: "Opening",
        language: "en",
        scanlators: ["Group"],
        thumbnail: "https://example.com/t.jpg",
        url: URL(string: "https://example.com/c/1"),
        locked: true,
        dateUploaded: Date(timeIntervalSince1970: 1_700_000_000)
    )

    private static let fullManga = Manga(
        sourceKey: "",
        key: "m-1",
        title: "Title",
        description: "About",
        cover: "https://example.com/c.jpg",
        authors: ["Author"],
        artists: ["Artist"],
        tags: ["Tag"],
        url: URL(string: "https://example.com/m/1"),
        viewer: .rightToLeft,
        contentRating: .suggestive,
        status: .ongoing,
        nextUpdateTime: 1_700_000_100,
        updateStrategy: .never
    )

    @Test func decodesFullManga() throws {
        let manga = try JSONDecoder().decode(Manga.self, from: fixture("manga-full.json"))
        #expect(manga == Self.fullManga)
    }

    @Test func decodesMinimalManga() throws {
        let manga = try JSONDecoder().decode(Manga.self, from: fixture("manga-minimal.json"))
        #expect(manga == Manga(sourceKey: "", key: "m-2", title: "Bare"))
        #expect(manga.url == nil)
        #expect(manga.cover == nil)
        #expect(manga.chapters == nil)
    }

    @Test func decodesFullChapter() throws {
        let chapter = try JSONDecoder().decode(Chapter.self, from: fixture("chapter-full.json"))
        #expect(chapter == Self.fullChapter)
        #expect(chapter.id == "ch-1")
    }

    @Test func decodesMinimalChapter() throws {
        let chapter = try JSONDecoder().decode(Chapter.self, from: fixture("chapter-minimal.json"))
        #expect(chapter == Chapter(key: "ch-2"))
    }

    @Test func decodesDownloadQueue() throws {
        struct Entry: Codable {
            let manga: Manga
            let chapter: Chapter
        }
        let entries = try JSONDecoder().decode([Entry].self, from: fixture("download-queue.json"))
        #expect(entries.count == 1)
        var expected = Self.fullManga
        expected.chapters = [Self.fullChapter]
        #expect(entries[0].manga == expected)
        #expect(entries[0].chapter == Self.fullChapter)
    }

    @Test func decodesSourceKeyAsStringObjectOrMissing() throws {
        let string = #"{"sourceKey":"komga","key":"k","title":"T"}"#
        let object = #"{"sourceKey":{},"key":"k","title":"T"}"#
        let missing = #"{"key":"k","title":"T"}"#
        let decoder = JSONDecoder()
        #expect(try decoder.decode(Manga.self, from: Data(string.utf8)).sourceKey == "komga")
        #expect(try decoder.decode(Manga.self, from: Data(object.utf8)).sourceKey == "")
        #expect(try decoder.decode(Manga.self, from: Data(missing.utf8)).sourceKey == "")
    }

    @Test(arguments: ["manga-full.json", "manga-minimal.json"])
    func mangaRoundTrip(name: String) throws {
        let data = try fixture(name)
        let manga = try JSONDecoder().decode(Manga.self, from: data)
        let encoded = try encode(manga)
        #expect(try JSONDecoder().decode(Manga.self, from: encoded) == manga)

        var original = try #require(jsonObject(data) as? [String: Any])
        let reencoded = try #require(jsonObject(encoded) as? [String: Any])
        #expect(reencoded["sourceKey"] as? String == "")
        original["sourceKey"] = ""
        #expect(NSDictionary(dictionary: original).isEqual(to: reencoded))
    }

    @Test(arguments: ["chapter-full.json", "chapter-minimal.json"])
    func chapterRoundTrip(name: String) throws {
        let data = try fixture(name)
        let chapter = try JSONDecoder().decode(Chapter.self, from: data)
        let encoded = try encode(chapter)
        #expect(try JSONDecoder().decode(Chapter.self, from: encoded) == chapter)
        let original = try #require(jsonObject(data) as? [String: Any])
        let reencoded = try #require(jsonObject(encoded) as? [String: Any])
        #expect(NSDictionary(dictionary: original).isEqual(to: reencoded))
    }

    @Test func downloadQueueRoundTrip() throws {
        struct Identifier: Codable, Equatable {
            let chapterKey: String
            let mangaKey: String
            let sourceKey: String
        }
        struct Entry: Codable {
            let chapter: Chapter
            let chapterIdentifier: Identifier
            let manga: Manga
            let progress: Int
            let status: Int
            let total: Int
        }
        let data = try fixture("download-queue.json")
        let entries = try JSONDecoder().decode([Entry].self, from: data)
        let encoded = try encode(entries)
        let decoded = try JSONDecoder().decode([Entry].self, from: encoded)
        #expect(decoded.map(\.manga) == entries.map(\.manga))
        #expect(decoded.map(\.chapter) == entries.map(\.chapter))
        #expect(decoded.map(\.chapterIdentifier) == entries.map(\.chapterIdentifier))

        var original = try #require(jsonObject(data) as? [[String: Any]])
        let reencoded = try #require(jsonObject(encoded) as? [[String: Any]])
        var manga = try #require(original[0]["manga"] as? [String: Any])
        manga["sourceKey"] = ""
        original[0]["manga"] = manga
        #expect(NSArray(array: original).isEqual(to: reencoded))
    }

    @Test func encodesStoredRawValues() throws {
        let object = try #require(jsonObject(encode(Self.fullManga)) as? [String: Any])
        #expect(object["status"] as? Int == 1)
        #expect(object["contentRating"] as? Int == 2)
        #expect(object["viewer"] as? Int == 2)
        #expect(object["updateStrategy"] as? Int == 1)
        #expect(object["url"] as? String == "https://example.com/m/1")
        let chapter = try #require(jsonObject(encode(Self.fullChapter)) as? [String: Any])
        #expect(chapter["dateUploaded"] as? Double == 1_700_000_000)
    }

    @Test func enumRawValues() {
        #expect(PublishingStatus.allCases.map(\.rawValue) == [0, 1, 2, 3, 4])
        #expect(PublishingStatus.hiatus.rawValue == 4)
        #expect(ContentRating.nsfw.rawValue == 3)
        #expect(Viewer.leftToRight.rawValue == 1)
        #expect(Viewer.webtoon.rawValue == 4)
        #expect(UpdateStrategy.always.rawValue == 0)
    }
}
