import CoreGraphics
import Foundation

struct StripPlan {
    struct Piece {
        let id: ObjectIdentifier?
        let top: CGFloat
        let height: CGFloat
        var bottom: CGFloat { top + height }
    }

    struct Mark {
        fileprivate enum Depth { case points(CGFloat), share(CGFloat) }

        fileprivate let id: ObjectIdentifier?
        fileprivate let path: IndexPath?
        fileprivate let depth: Depth
        fileprivate let line: CGFloat
    }

    static func mark(topOf path: IndexPath, id: ObjectIdentifier?) -> Mark {
        Mark(id: id, path: path, depth: .points(0), line: 0)
    }

    let width: CGFloat
    let gap: CGFloat
    private(set) var chapters: [[Piece]] = []
    private(set) var height: CGFloat = 0

    init(width: CGFloat = 0, gap: CGFloat = 0) { (self.width, self.gap) = (width, gap) }

    mutating func add(_ pieces: [(id: ObjectIdentifier?, height: CGFloat)]) {
        chapters.append(pieces.map { piece in
            defer { height += piece.height + gap }
            return Piece(id: piece.id, top: height, height: piece.height)
        })
    }

    func piece(at path: IndexPath) -> Piece? {
        guard chapters.indices.contains(path.section), chapters[path.section].indices.contains(path.item) else { return nil }
        return chapters[path.section][path.item]
    }

    func frame(at path: IndexPath) -> CGRect? {
        piece(at: path).map { CGRect(x: 0, y: $0.top, width: width, height: $0.height) }
    }

    func path(at y: CGFloat) -> IndexPath? {
        var last: IndexPath?
        for (section, pieces) in chapters.enumerated() {
            guard let end = pieces.last else { continue }
            last = IndexPath(item: pieces.count - 1, section: section)
            if y < end.bottom, let item = pieces.firstIndex(where: { $0.height > 0 && y < $0.bottom }) {
                return IndexPath(item: item, section: section)
            }
        }
        return last
    }

    func paths(from top: CGFloat, to foot: CGFloat) -> [IndexPath] {
        var found: [IndexPath] = []
        for (section, pieces) in chapters.enumerated() {
            guard let first = pieces.first, let last = pieces.last, last.bottom > top else { continue }
            guard first.top < foot else { break }
            for (item, piece) in pieces.enumerated() where piece.height > 0 && piece.bottom > top && piece.top < foot {
                found.append(IndexPath(item: item, section: section))
            }
        }
        return found
    }

    func reachable(_ y: CGFloat, screen: CGFloat) -> CGFloat { min(max(0, y), max(0, height - screen)) }

    func mark(atTop offset: CGFloat) -> Mark? {
        guard let path = path(at: offset), let piece = piece(at: path), let id = piece.id else { return nil }
        return Mark(id: id, path: nil, depth: .points(offset - piece.top), line: 0)
    }

    func mark(inMiddleOf screen: CGFloat, at offset: CGFloat) -> Mark? {
        let middle = offset + screen / 2
        guard let path = path(at: middle), let piece = piece(at: path) else { return nil }
        return Mark(id: piece.id, path: path, depth: .share(piece.height > 0 ? (middle - piece.top) / piece.height : 0), line: 0.5)
    }

    func offset(showing mark: Mark, screen: CGFloat) -> CGFloat? {
        guard let piece = piece(of: mark) else { return nil }
        let depth = switch mark.depth {
        case .points(let points): points
        case .share(let share): piece.height * share
        }
        return piece.top + depth - screen * mark.line
    }

    private func piece(of mark: Mark) -> Piece? {
        if let id = mark.id {
            for pieces in chapters {
                if let piece = pieces.first(where: { $0.id == id }) { return piece }
            }
        }
        return mark.path.flatMap(piece(at:))
    }
}
