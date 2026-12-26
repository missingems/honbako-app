import Foundation

struct HonbakoTimedCache<Value> {
    let lifetime: TimeInterval
    let capacity: Int
    private var entries: [String: (stored: Date, value: Value)] = [:]

    init(lifetime: TimeInterval, capacity: Int) {
        self.lifetime = lifetime
        self.capacity = max(1, capacity)
    }

    mutating func value(for key: String, at now: Date = .now) -> Value? {
        guard let entry = entries[key] else { return nil }
        guard now.timeIntervalSince(entry.stored) < lifetime else {
            entries[key] = nil
            return nil
        }
        return entry.value
    }

    mutating func store(_ value: Value, for key: String, at now: Date = .now) {
        entries = entries.filter { now.timeIntervalSince($0.value.stored) < lifetime }
        if entries[key] == nil, entries.count >= capacity,
           let oldest = entries.min(by: { $0.value.stored < $1.value.stored })?.key {
            entries[oldest] = nil
        }
        entries[key] = (now, value)
    }
}
