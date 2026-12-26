@testable import Honbako
import HonbakoKit
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Library search") struct HonbakoLibrarySearchTests {
    private func book(_ title: String, author: String? = nil, source: String = "a") -> HonbakoBook {
        HonbakoBook(manga: .init(sourceKey: source, key: title, title: title, authors: author.map { [$0] }), isInLibrary: true)
    }

    @Test("Own books are found by title or author, the closest titles first")
    func matches() {
        let library = [book("The Moon", author: "Ann"), book("Moonlight"), book("Moon"), book("Tides", author: "Moon Park"), book("Orbit")]
        let matches = HonbakoLibraryMatches()
        #expect(matches.books(matching: "moon", in: library).map(\.title) == ["Moon", "Moonlight", "The Moon", "Tides"])
        #expect(matches.books(matching: "  ", in: library).isEmpty)
        #expect(matches.books(matching: "zebra", in: library).isEmpty)
    }

    @Test("A book added while the same words are searched is found")
    func followsLibrary() {
        let matches = HonbakoLibraryMatches()
        #expect(matches.books(matching: "moon", in: [book("Orbit")]).isEmpty)
        #expect(matches.books(matching: "moon", in: [book("Orbit"), book("Moon")]).map(\.title) == ["Moon"])
        #expect(matches.books(matching: "orbit", in: [book("Orbit"), book("Moon")]).map(\.title) == ["Orbit"])
    }

    @Test("A book shown as the reader's own isn't shown again under its source")
    func noDuplicates() {
        let own = [book("Moon")]
        let sections = [HonbakoSearchSourceSection(sourceKey: "a", name: "A", books: [book("Moon"), book("Moonlight")]),
                        HonbakoSearchSourceSection(sourceKey: "b", name: "B", books: [book("Moon", source: "b")]),
                        HonbakoSearchSourceSection(sourceKey: "c", name: "C", books: [book("Moon")])]
        let shown = HonbakoLibrarySearchView.sections(sections, without: own)
        #expect(shown.map(\.sourceKey) == ["a", "b"], "The same title elsewhere is another edition; an empty source has no heading")
        #expect(shown.map { $0.books.map(\.title) } == [["Moonlight"], ["Moon"]])
        #expect(HonbakoLibrarySearchView.sections(sections, without: []).count == 3)
    }
}

@MainActor
@Suite("Books added from a search") struct HonbakoLibrarySearchAddedTests {
    @Test("A book just added stays among its results; one no longer there is the reader's own")
    func own() {
        func book(_ key: String) -> HonbakoBook { HonbakoBook(manga: .init(sourceKey: "a", key: key, title: key)) }
        let books = [book("1"), book("2"), book("3")]
        let sections = [HonbakoSearchSourceSection(sourceKey: "a", name: "A", books: [book("1"), book("2")])]
        let own = HonbakoLibrarySearchView.own(books, without: [book("2").id, book("3").id], in: sections)
        #expect(own.map(\.manga.key) == ["1", "3"])
        #expect(HonbakoLibrarySearchView.own(books, without: [], in: sections).count == 3)
    }
}

@MainActor
@Suite("Cloth margins") struct HonbakoClothMarginsTests {
    @Test("A hardback takes exactly the room a paperback does, at every width a shelf can have")
    func sameRoom() {
        for width in stride(from: CGFloat(100), through: 320, by: 0.25) {
            func size(_ share: CGFloat) -> CGSize {
                let view = HonbakoClothMargins(share: share, onLeading: true) { Color.black.aspectRatio(0.68, contentMode: .fit) }
                return UIHostingController(rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true))
                    .sizeThatFits(in: CGSize(width: width, height: 2000))
            }
            let plain = size(0), cloth = size(0.107)
            #expect(abs(plain.width - cloth.width) < 0.51 && abs(plain.height - cloth.height) < 0.51, "at \(width)")
            if abs(plain.height - cloth.height) >= 0.51 { return }
        }
    }
}
