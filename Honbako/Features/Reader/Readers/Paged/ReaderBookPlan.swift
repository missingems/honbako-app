import Foundation

struct ReaderBookPlan: Equatable {
    enum Slot: Hashable {
        case page(Int)
        case wideLeft(Int)
        case wideRight(Int)
        case blank(Int)

        var canonicalIndex: Int? {
            switch self {
                case .page(let index), .wideLeft(let index), .wideRight(let index): index
                case .blank: nil
            }
        }
    }

    let groups: [[Slot]]
    var slots: [Slot] { groups.flatMap { $0 } }

    init(canonicalGroups: [[Int]], wideIndices: Set<Int> = [], leadingBlankIndices: Set<Int> = [], readingMode: ReadingMode, frontmatterIndex: Int? = nil) {
        groups = canonicalGroups.compactMap { indices in
            guard let first = indices.first else { return nil }
            if first == frontmatterIndex {
                return readingMode == .rtl ? [.page(first), .blank(first)] : [.blank(first), .page(first)]
            }
            if indices.count == 2 { return indices.map(Slot.page) }
            if wideIndices.contains(first) {
                return readingMode == .rtl ? [.wideRight(first), .wideLeft(first)] : [.wideLeft(first), .wideRight(first)]
            }
            return leadingBlankIndices.contains(first) ? [.blank(first), .page(first)] : [.page(first), .blank(first)]
        }
    }

    func physicalSlots(in group: Int, readingMode: ReadingMode) -> [Slot] {
        guard groups.indices.contains(group) else { return [] }
        return readingMode == .rtl ? groups[group].reversed() : groups[group]
    }

    func slot(behind slot: Slot, readingMode: ReadingMode) -> Slot? {
        guard let group = groupIndex(containing: slot) else { return nil }
        let own = readingSlots(in: group, readingMode: readingMode)
        guard own.count == 2, let position = own.firstIndex(of: slot) else { return nil }
        let neighbour = readingSlots(in: group + (position == 1 ? 1 : -1), readingMode: readingMode)
        guard neighbour.count == 2 else { return nil }
        return position == 1 ? neighbour[0] : neighbour[1]
    }

    func readingSlots(in group: Int, readingMode: ReadingMode) -> [Slot] {
        guard groups.indices.contains(group) else { return [] }
        let slots = groups[group]
        let wide = slots.contains { if case .wideLeft = $0 { true } else { false } }
        return wide && readingMode == .rtl ? slots.reversed() : slots
    }

    func groupIndex(containing slot: Slot) -> Int? { groups.firstIndex { $0.contains(slot) } }
    func groupIndex(containingCanonicalIndex index: Int) -> Int? {
        groups.firstIndex { $0.contains { $0.canonicalIndex == index } }
    }

    func adjacentSlot(to slot: Slot, after: Bool, readingMode: ReadingMode) -> Slot? {
        let all = slots
        guard let index = all.firstIndex(of: slot) else { return nil }
        let step = (after != (readingMode == .rtl)) ? 1 : -1
        let next = index + step
        return all.indices.contains(next) ? all[next] : nil
    }
}
