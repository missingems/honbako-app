import HonbakoKit
import Combine
import UIKit

@MainActor
protocol HonbakoVolumeProviding: AnyObject {
    func volumes(for book: HonbakoBook) async -> [HonbakoChapterSnapshot]
    func artwork(for volume: HonbakoChapterSnapshot, book: HonbakoBook) async -> HonbakoVolumeArtwork?
    func seriesCover(for book: HonbakoBook) async -> UIImage?
}

@MainActor
final class HonbakoLibraryVolumeProvider: HonbakoVolumeProviding {
    private let store: HonbakoLibraryStore

    init(store: HonbakoLibraryStore) { self.store = store }

    func volumes(for book: HonbakoBook) async -> [HonbakoChapterSnapshot] {
        await store.chapterSnapshots(for: book)
    }

    func artwork(for volume: HonbakoChapterSnapshot, book: HonbakoBook) async -> HonbakoVolumeArtwork? {
        await HonbakoVolumeCoverStore.shared.artwork(for: volume.chapter, manga: book.manga)
    }

    func seriesCover(for book: HonbakoBook) async -> UIImage? {
        await HonbakoCoverArtworkLoader.shared.loadCover(for: book.seriesCoverBook)
    }
}

@MainActor
final class HonbakoVolumeShelfModel: ObservableObject {
    let book: HonbakoBook
    @Published private(set) var volumes: [HonbakoChapterSnapshot] = []
    @Published private(set) var artwork: [String: HonbakoVolumeArtwork] = [:]
    @Published private(set) var seriesCover: UIImage?
    @Published var arrivingKeys: Set<String> = []
    var openedKey: String?
    @Published var focusKey: String?
    private let provider: HonbakoVolumeProviding
    private var firstLoad: Task<Void, Never>?
    private var requestedArtwork: Set<String> = []
    private var generation = 0

    init(book: HonbakoBook, provider: HonbakoVolumeProviding) {
        self.book = book
        self.provider = provider
    }

    var countLabel: String {
        let count = volumes.count
        let areChapters = book.itemsAreChapters
            ?? HonbakoSeriesVolumes.areChapters(volumes.map(\.chapter), sourceKey: book.sourceKey)
        return areChapters ? String(localized: "\(count) chapters") : String(localized: "\(count) volumes")
    }

    var continueVolume: HonbakoChapterSnapshot? {
        volumes.first(where: \.isCurrent) ?? volumes.first { !$0.completed && $0.canRead }
    }

    func cover(for volume: HonbakoChapterSnapshot) -> UIImage? {
        artwork[volume.chapter.key]?.image ?? HonbakoVolumeFallbackCover.image(series: seriesCover,
            seriesID: volume.id.mangaIdentifier, numeral: HonbakoSeriesVolumes.numeral(for: volume.chapter))
    }

    func prepare() async {
        if let firstLoad { return await firstLoad.value }
        let task = Task { await reload() }
        firstLoad = task
        await task.value
    }

    func stack(limit: Int) -> [HonbakoChapterSnapshot] {
        guard let top = continueVolume ?? volumes.first,
              let index = volumes.firstIndex(where: { $0.chapter.key == top.chapter.key }) else { return [] }
        let after = volumes[volumes.index(after: index)...]
        let before = volumes[..<index].reversed()
        return [top] + Array((after + before).prefix(max(0, limit - 1)))
    }

    func reload() async {
        generation += 1
        let current = generation
        let loaded = HonbakoSeriesVolumes.ascending(await provider.volumes(for: book))
        guard current == generation else { return }
        volumes = loaded
        if seriesCover == nil { seriesCover = await provider.seriesCover(for: book) }
    }

    func loadArtwork(for volume: HonbakoChapterSnapshot) async {
        let key = volume.chapter.key
        guard requestedArtwork.insert(key).inserted else { return }
        if let loaded = await provider.artwork(for: volume, book: book) { artwork[key] = loaded }
        else { requestedArtwork.remove(key) }
    }
}
