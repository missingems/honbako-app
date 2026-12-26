@testable import Honbako
import Foundation
import Testing
import UIKit

@MainActor
@Suite struct HonbakoJapanesePageLoaderTests {
    @Test("Learning loads the original page, not a cropped filmstrip preview")
    func originalImages() async throws {
        let loader = HonbakoJapanesePageLoader()
        let image = HonbakoJapanesePracticePage.render()
        let inline = ChapterPage(sourceId: "sample.books", chapterId: "ja", image: image)
        let result = try #require(await loader.image(for: inline, source: nil))
        #expect(result === image)
        let data = try #require(image.pngData())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let local = ChapterPage(sourceId: "sample.books", chapterId: "ja", imageURL: file.absoluteString)
        let loaded = try #require(await loader.image(for: local, source: nil))
        #expect(loaded.size == image.size)
    }

    @Test("Text pages and missing pictures are never sent for image recognition")
    func excludesNonPages() async {
        let loader = HonbakoJapanesePageLoader()
        let text = ChapterPage(sourceId: "test", chapterId: "one", text: "text page")
        #expect(await loader.image(for: text, source: nil) == nil)
        let invalid = ChapterPage(sourceId: "test", chapterId: "one")
        #expect(await loader.image(for: invalid, source: nil) == nil)
    }
}
