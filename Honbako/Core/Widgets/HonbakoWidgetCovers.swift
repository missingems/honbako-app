import UIKit

@MainActor
final class HonbakoWidgetCovers {
    typealias Loader = @MainActor (HonbakoBook) async -> UIImage?

    var settled: (() -> Void)?
    private(set) var pictures: [String: UIImage] = [:]
    private var loading: [String: Task<Void, Never>] = [:]
    private var missed: Set<String> = []
    private var opened: String?
    private let volumeCover: Loader
    private let seriesCover: Loader

    init(volumeCover: @escaping Loader = HonbakoWidgetCovers.volumeCover, seriesCover: @escaping Loader = HonbakoWidgetCovers.seriesCover) {
        self.volumeCover = volumeCover
        self.seriesCover = seriesCover
    }

    func open(_ book: HonbakoBook) {
        guard let cover = HonbakoWidgetFiles.Cover(book) else { return }
        if let opened, opened != cover.name { pictures[opened] = nil }
        opened = cover.name
        missed.remove(cover.name)
        fetch([book], missing: [cover.name])
    }

    func fetch(_ books: [HonbakoBook], missing names: Set<String>) {
        for book in books {
            guard let cover = HonbakoWidgetFiles.Cover(book), names.contains(cover.name),
                  pictures[cover.name] == nil, loading[cover.name] == nil, !missed.contains(cover.name) else { continue }
            let time = HonbakoBackgroundTask("Fetch a widget's cover")
            loading[cover.name] = Task {
                await load(cover, of: book)
                loading[cover.name] = nil
                settled?()
                time.end()
            }
        }
    }

    func tryAgain() { missed = [] }

    func wait(atMost limit: Duration) async {
        let running = Array(loading.values)
        guard !running.isEmpty else { return }
        let done = HonbakoCoverBatchCompletion()
        Task {
            for task in running { await task.value }
            done.finish()
        }
        let deadline = Task {
            try? await Task.sleep(for: limit)
            done.finish()
        }
        await done.wait()
        deadline.cancel()
    }

    func wrote(_ written: Set<String>, for covers: [HonbakoWidgetFiles.Cover]) {
        let named = Set(covers.flatMap(\.names))
        pictures = pictures.filter { !written.contains($0.key) && ($0.key == opened || named.contains($0.key)) }
    }

    private func load(_ cover: HonbakoWidgetFiles.Cover, of book: HonbakoBook) async {
        guard book.coverVolume != nil else {
            if let image = await seriesCover(book) { pictures[cover.name] = image } else { missed.insert(cover.name) }
            return
        }
        if let image = await volumeCover(book) {
            pictures[cover.name] = image
            return
        }
        missed.insert(cover.name)
        if let standIn = cover.standIn, let image = await seriesCover(book.seriesCoverBook) { pictures[standIn] = image }
    }

    private static func volumeCover(_ book: HonbakoBook) async -> UIImage? {
        guard let volume = book.coverVolume else { return nil }
        return await HonbakoVolumeCoverStore.shared.artwork(for: volume, manga: book.manga)?.image
    }

    private static func seriesCover(_ book: HonbakoBook) async -> UIImage? {
        await HonbakoCoverArtworkLoader.shared.loadCover(for: book)
    }
}
