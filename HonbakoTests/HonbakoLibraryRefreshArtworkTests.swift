@testable import Honbako
import Foundation
import HonbakoKit
import Combine
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoLibraryRefreshArtworkTests {
    @Test("Metadata and library membership refresh without rerunning the initial cover cohort")
    func refreshKeepsArtworkIndependent() async {
        let state = SnapshotState()
        let store = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in await state.prepared() },
            snapshotLoader: { state.snapshot })
        await store.refresh()
        #expect(state.preparations == 1)
        #expect(store.library == state.snapshot.saved)

        var renamed = state.snapshot.saved[0].manga
        renamed.title = "Updated title"
        let changed = HonbakoBook(manga: renamed, chapterLabel: "Chapter 2", pageLabel: "Page 6", progress: 0.5, isInLibrary: true)
        let added = HonbakoBook(manga: .init(sourceKey: "refresh-artwork-test", key: "second", title: "New book",
            cover: "https://example.com/new-cover.jpg"), isInLibrary: true)
        state.snapshot = .init(saved: [changed, added], recent: [changed])
        await store.refresh()
        #expect(store.library == [changed, added])
        #expect(store.recentlyRead == [changed])
        #expect(store.loadState == .loaded)
        #expect(state.preparations == 1, "Visible tiles load new artwork without preloading the entire library again")

        renamed.cover = "https://example.com/revised-cover.jpg"
        state.snapshot = .init(saved: [HonbakoBook(manga: renamed, isInLibrary: true)], recent: [])
        await store.refresh()
        #expect(store.library == state.snapshot.saved)
        #expect(state.preparations == 1)
    }

    @Test("An unchanged library snapshot is not republished on foreground or return refresh")
    func unchangedRefreshDoesNotReplaceTheLibrary() async {
        let state = SnapshotState()
        let store = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in await state.prepared() },
            snapshotLoader: { state.snapshot })
        var publications = 0
        let subscription = store.$library.dropFirst().sink { _ in publications += 1 }
        defer { subscription.cancel() }
        await store.refresh()
        #expect(publications == 1)
        await store.refresh()
        await store.refresh()
        #expect(await store.refreshForReturn())
        #expect(publications == 1)
        #expect(state.preparations == 1)
    }

    @MainActor
    private final class SnapshotState {
        var preparations = 0
        var snapshot = HonbakoLibrarySnapshot(saved: [HonbakoBook(manga: HonbakoKit.Manga(
            sourceKey: "refresh-artwork-test", key: "first", title: "Original title",
            cover: "https://example.com/original-cover.jpg"), isInLibrary: true)], recent: [])
        func prepared() { preparations += 1 }
    }
}
