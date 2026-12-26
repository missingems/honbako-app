import HonbakoKit

struct HonbakoLibraryShelves: Equatable {
    let reading: [HonbakoBook]
    let finished: [HonbakoBook]

    init(books: [HonbakoBook] = [], stableIDs: [String] = [],
         sort: HonbakoLibrarySort = .newChapters) {
        switch sort {
        case .newChapters:
            reading = HonbakoLibraryShelfSummary.readingOrder(books, stableIDs: stableIDs)
        case .recentlyRead:
            reading = HonbakoLibraryShelfSummary.recentlyReadOrder(books, stableIDs: stableIDs)
        }
        finished = HonbakoLibraryShelfSummary.finishedOrder(books, hidden: false)
    }

    func visibleCount(hideFinished: Bool) -> Int {
        reading.count + (hideFinished ? 0 : finished.count)
    }
}
