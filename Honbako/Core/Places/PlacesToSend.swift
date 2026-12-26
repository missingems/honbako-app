import Foundation

struct PlacesToSend {
    struct Note: Codable, Sendable {
        let server, link: String
        let chapter: ChapterIdentifier
        let place: ReadingPlace
        var failures = 0

        private enum CodingKeys: String, CodingKey {
            case server = "trackerId", link = "trackId", chapter = "chapterId", place = "progress", failures = "failCount"
        }

        fileprivate func isAboutTheSame(as other: Note) -> Bool {
            chapter == other.chapter && server == other.server && link == other.link
        }
    }

    private struct File: Codable { let pendingPageUpdates: [Note] }

    static let key = "Tracker.pageTrackingState"
    private static let tries = 3

    private var notes: [(number: Int, note: Note)]
    private var lastNumber: Int
    private let defaults: UserDefaults

    init(in defaults: UserDefaults) {
        let saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(File.self, from: $0) }
        self.defaults = defaults
        notes = (saved?.pendingPageUpdates ?? []).enumerated().map { ($0.offset, $0.element) }
        lastNumber = notes.count
    }

    mutating func add(_ new: [Note]) {
        for note in new {
            notes.removeAll { $0.note.isAboutTheSame(as: note) }
            lastNumber += 1
            notes.append((lastNumber, note))
        }
        save()
    }

    func next(besides tried: Set<Int>) -> (number: Int, note: Note)? {
        notes.first { !tried.contains($0.number) }
    }

    mutating func settle(_ number: Int, arrived: Bool) {
        guard let index = notes.firstIndex(where: { $0.number == number }) else { return }
        notes[index].note.failures += arrived ? 0 : 1
        if arrived || notes[index].note.failures >= Self.tries { notes.remove(at: index) }
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(File(pendingPageUpdates: notes.map(\.note))) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
