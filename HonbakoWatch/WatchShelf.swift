import Observation
import UIKit

@MainActor
@Observable
final class WatchShelf {
    private(set) var total: Int?
    private(set) var sources: [HonbakoRemoteSource] = []
    private(set) var source: HonbakoRemoteSource?
    private(set) var covers: [String: UIImage] = [:]
    private(set) var isUnknown = false

    private var books: [Int: HonbakoRemoteBook] = [:]
    @ObservationIgnored private let phone: PhoneLink
    @ObservationIgnored private var device = HonbakoRemoteDevice.phone.id
    @ObservationIgnored private var fetching: Set<Int> = []
    @ObservationIgnored private var drawing: Set<String> = []
    @ObservationIgnored private var bare: Set<String> = []
    @ObservationIgnored private var round = 0
    private static let keptCovers = 12

    init(phone: PhoneLink) { self.phone = phone }

    func book(_ index: Int) -> HonbakoRemoteBook? { books[index] }

    func turn(to device: String) {
        self.device = device
        (source, sources) = (nil, [])
        startOver()
    }

    func show(_ source: HonbakoRemoteSource?) {
        self.source = source
        startOver()
        look(around: 0)
    }

    private func startOver() {
        round += 1
        (total, books, covers, fetching, drawing, bare, isUnknown) = (nil, [:], [:], [], [], [], false)
    }

    func look(around index: Int) {
        let stretch = HonbakoRemoteShelf.stretch
        for place in [index, index + stretch / 2, index - stretch / 2] where place >= 0 && place < total ?? 1 && books[place] == nil {
            fetch(from: place / stretch * stretch)
        }
        for place in [index, index + 1, index - 1, index + 2] { if let book = books[place] { draw(book) } }
        guard covers.count > Self.keptCovers else { return }
        let near = Set((index - 4...index + 6).compactMap { books[$0]?.id })
        covers = covers.filter { near.contains($0.key) }
    }

    private func fetch(from start: Int) {
        guard fetching.insert(start).inserted else { return }
        let round = round
        Task {
            let answer = await phone.call(.shelf(source: source?.id, from: start), on: device)
            guard round == self.round else { return }
            fetching.remove(start)
            guard case .shelf(let shelf)? = answer else {
                isUnknown = total == nil
                return
            }
            isUnknown = false
            total = shelf.total
            if source == nil, start == 0 { sources = shelf.sources }
            for (offset, book) in shelf.books.enumerated() { books[shelf.from + offset] = book }
            if start == 0 { shelf.books.prefix(2).forEach(draw) }
        }
    }

    private func draw(_ book: HonbakoRemoteBook) {
        guard covers[book.id] == nil, !bare.contains(book.id), drawing.count < 4, drawing.insert(book.id).inserted else { return }
        let round = round
        Task {
            let answer = await phone.call(.cover(source: book.source, manga: book.manga), on: device)
            guard round == self.round else { return }
            drawing.remove(book.id)
            guard case .cover(let data)? = answer else { return }
            if let cover = data.flatMap(UIImage.init(data:)) { covers[book.id] = cover } else { bare.insert(book.id) }
        }
    }
}
