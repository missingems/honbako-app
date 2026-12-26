import Foundation
import HonbakoKit

struct HonbakoSourceFilterState: Equatable {
    let filters: [HonbakoKit.Filter]
    private(set) var values: [String: HonbakoKit.FilterValue] = [:]

    init(filters: [HonbakoKit.Filter], applied: [HonbakoKit.FilterValue] = []) {
        self.filters = filters
        for filter in filters { values[filter.id] = filter.start }
        applied.forEach { set($0) }
    }

    func value(_ id: String) -> HonbakoKit.FilterValue? { values[id] }

    mutating func set(_ value: HonbakoKit.FilterValue) {
        guard values.keys.contains(value.id) else { return }
        values[value.id] = value
    }

    mutating func reset() { self = .init(filters: filters) }

    var changed: [HonbakoKit.FilterValue] {
        filters.compactMap { filter in
            guard let value = values[filter.id], value != filter.start else { return nil }
            if case .text(_, let text) = value, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
            return value
        }
    }

    static func cycle(_ id: String, in value: HonbakoKit.FilterValue, canExclude: Bool) -> HonbakoKit.FilterValue {
        guard case .multiselect(let filterID, var included, var excluded) = value else { return value }
        if included.contains(id) {
            included.removeAll { $0 == id }
            if canExclude { excluded.append(id) }
        } else if excluded.contains(id) {
            excluded.removeAll { $0 == id }
        } else {
            included.append(id)
        }
        return .multiselect(id: filterID, included: included, excluded: excluded)
    }
}

extension HonbakoKit.Filter {
    var sorts: Bool { if case .sort = kind { true } else { false } }

    var start: HonbakoKit.FilterValue? {
        switch kind {
        case .text: .text(id: id, value: "")
        case .pickAny: .multiselect(id: id, included: [], excluded: [])
        case .pickOne(let options): options.first.map { .select(id: id, value: $0.id) }
        case .sort(let orders, let initial):
            orders.isEmpty ? nil : .sort(.init(id: id, index: min(initial.index, orders.count - 1), ascending: initial.ascending))
        }
    }
}

extension HonbakoKit.FilterValue {
    var sorts: Bool { if case .sort = self { true } else { false } }
}
