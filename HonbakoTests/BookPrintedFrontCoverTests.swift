import SwiftUI
import Testing
import UIKit
@testable import Honbako

@MainActor
struct BookPrintedFrontCoverTests {
    @Test("A printed title cover sets its type by the cover's width")
    func titleFollowsWidth() {
        #expect(BookPrintedFrontCover.titleSize(forWidth: 60) == 12)
        #expect(BookPrintedFrontCover.titleSize(forWidth: 170) == 17)
        #expect(BookPrintedFrontCover.titleSize(forWidth: 400) == 26)
    }

    @Test("A printed title cover renders at shelf and opening sizes")
    func renders() throws {
        let book = BookPresentation(id: "preview", title: "The Bookshop Between Pages", author: "Honbako Original")
        for (name, size) in [("tile", CGSize(width: 170, height: 250)), ("opening", CGSize(width: 330, height: 485))] {
            let renderer = ImageRenderer(content: BookPrintedFrontCover(book: book)
                .frame(width: size.width, height: size.height).environment(\.colorScheme, .light))
            renderer.scale = 3
            let image = try #require(renderer.uiImage)
            #expect(image.size == size)
            if let directory = ProcessInfo.processInfo.environment["HONBAKO_COVER_PREVIEW_DIR"] {
                try image.pngData()?.write(to: URL(fileURLWithPath: directory).appendingPathComponent("cover-\(name).png"))
            }
        }
    }
}
