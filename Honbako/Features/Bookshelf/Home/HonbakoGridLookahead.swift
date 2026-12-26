import Foundation

@MainActor
final class HonbakoCoversAhead {
    static let shared = HonbakoCoversAhead { HonbakoCoverArtworkLoader.shared.prefetch($0) }
    private let prefetch: @MainActor ([HonbakoBook]) -> Void
    private weak var owner: HonbakoGridLookahead?

    init(prefetch: @escaping @MainActor ([HonbakoBook]) -> Void) { self.prefetch = prefetch }

    func want(_ books: [HonbakoBook], for grid: HonbakoGridLookahead) {
        owner = grid
        prefetch(books)
    }

    func letGo(_ grid: HonbakoGridLookahead) {
        guard belongs(to: grid) else { return }
        owner = nil
        prefetch([])
    }

    func belongs(to grid: HonbakoGridLookahead) -> Bool { owner === grid }
}

@MainActor
final class HonbakoGridLookahead {
    private let covers: HonbakoCoversAhead
    private var books: [HonbakoBook] = []
    private var places: [MangaIdentifier: Int] = [:]
    private var columns = 1
    private(set) var screenful = 1
    private var edge: Int?
    private var goesBack = false
    private var isOnTop = false
    private var asking: Task<Void, Never>?

    init(covers: HonbakoCoversAhead = .shared) { self.covers = covers }

    func show(_ books: [HonbakoBook], columns: Int, screenful: Int, isOnTop: Bool) {
        self.columns = max(1, columns)
        self.screenful = max(1, screenful)
        let isMore = take(books)
        let turns = isOnTop != self.isOnTop
        self.isOnTop = isOnTop
        if turns || isOnTop && isMore && edge != nil { ask() }
    }

    private func take(_ books: [HonbakoBook]) -> Bool {
        guard books != self.books else { return false }
        let isLonger = books.count >= self.books.count && zip(books, self.books).allSatisfy { $0.id == $1.id }
        let known = isLonger ? self.books.count : 0
        if !isLonger {
            places.removeAll(keepingCapacity: true)
            edge = nil
            goesBack = false
        }
        for (offset, book) in books[known...].enumerated() where places[book.id] == nil { places[book.id] = known + offset }
        self.books = books
        return isLonger
    }

    func leave() {
        asking?.cancel()
        asking = nil
        covers.letGo(self)
    }

    @discardableResult
    func appeared(_ id: MangaIdentifier) -> Int? {
        guard let place = places[id] else { return nil }
        let row = place / columns, last = edge.map { $0 / columns }
        edge = place
        if row != last { goesBack = last.map { row < $0 } ?? false }
        if isOnTop, row != last || !covers.belongs(to: self) { ask() }
        return place
    }

    private func ask() {
        guard asking == nil else { return }
        asking = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            asking = nil
            guard isOnTop else { return covers.letGo(self) }
            let window = edge.map { Self.window(at: $0, of: books.count, screenful: screenful, goesBack: goesBack) } ?? []
            covers.want(window.map { books[$0] }, for: self)
        }
    }

    nonisolated static func window(at edge: Int, of count: Int, screenful: Int, goesBack: Bool) -> [Int] {
        guard (0..<count).contains(edge) else { return [] }
        let up = Array(max(0, edge - screenful * 2)..<edge), down = Array((edge + 1)..<min(count, edge + 1 + screenful * 2))
        return goesBack
            ? up.reversed() + [edge] + down.prefix(screenful - 1)
            : down + [edge] + up.reversed().prefix(screenful - 1)
    }
}
