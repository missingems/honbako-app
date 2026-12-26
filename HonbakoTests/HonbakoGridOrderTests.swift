@testable import Honbako
import HonbakoKit
import Foundation
import Testing

@MainActor
struct HonbakoGridOrderTests {
    @Test("Opening books updates progress without moving their grid positions")
    func progressKeepsPositions() {
        var order = HonbakoGridOrder(defaults: nil)
        let catalog = [book("b"), book("a"), book("c")]
        let initial = order.books(catalog: catalog, library: [])
        let reading = book("c", page: 7, lastRead: .now)
        let updated = order.books(catalog: catalog, library: [reading, book("b")])
        #expect(updated.map(\.id) == initial.map(\.id))
        #expect(updated[2].pageLabel == "Page 7")
        #expect(updated[2].isInLibrary)
    }

    @Test("Saved series keep their volume count, so they still open into their volumes")
    func savedSeriesKeepVolumeCount() {
        var order = HonbakoGridOrder(defaults: nil)
        let series = HonbakoBook(manga: HonbakoKit.Manga(sourceKey: FilesSource.key, key: "dragons", title: "Dragons"),
                              volumeCount: 5)
        let shelf = order.books(catalog: [], library: [series])
        #expect(shelf.first?.volumeCount == 5)
        #expect(shelf.first?.opensVolumes == true)
    }

    @Test("Relaunch keeps the collection order and appends newly saved titles")
    func persistentOrder() throws {
        let suite = "HonbakoGridOrderTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var first = HonbakoGridOrder(defaults: defaults)
        let catalog = [book("b"), book("a"), book("c")]
        let initial = first.books(catalog: catalog, library: [])
        var relaunched = HonbakoGridOrder(defaults: defaults)
        let updated = relaunched.books(catalog: Array(catalog.reversed()), library: [book("z"), book("a"), book("d")])
        #expect(Array(updated.prefix(3)).map(\.id) == initial.map(\.id))
        #expect(updated.map(\.manga.key) == ["b", "a", "c", "d", "z"])
    }

    @Test("Missing catalogs retain positions and duplicate entries do not create extra covers")
    func unavailableSourcesKeepTheirSlots() {
        var order = HonbakoGridOrder(defaults: nil)
        _ = order.books(catalog: [book("b"), book("a"), book("b")], library: [])
        #expect(order.books(catalog: [], library: [book("a")]).map(\.manga.key) == ["a"])
        let restored = order.books(catalog: [book("a"), book("b")], library: [book("a")])
        #expect(restored.map(\.manga.key) == ["b", "a"])
        #expect(order.identifiers.count == 2)
    }

    private func book(_ key: String, page: Int? = nil, lastRead: Date? = nil) -> HonbakoBook {
        HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "en.example", key: key, title: key),
                 pageLabel: page.map { "Page \($0)" }, lastRead: lastRead)
    }
}
