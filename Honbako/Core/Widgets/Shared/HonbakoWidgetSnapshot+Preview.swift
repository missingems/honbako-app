#if HONBAKO_APP || HONBAKO_WIDGET_EXTENSION
import Foundation

extension HonbakoWidgetSnapshot {
    static var preview: Self {
        let now = Date.now
        return .init(generatedAt: now, proExpiresAt: now.addingTimeInterval(86400),
            resume: .init(sourceID: "preview", mangaID: "paper", title: "Paper Moon", chapter: "Chapter 3", page: 12, totalPages: 32, binding: .ordinary),
            updates: [.init(sourceID: "preview", mangaID: "paper", title: "Paper Moon", chapter: "Chapter 4", updateCount: 2, binding: .ordinary),
                      .init(sourceID: "preview", mangaID: "city", title: "The Quiet City", chapter: "Chapter 8", updateCount: 1, binding: .ordinary)],
            readingDays: (0..<7).map { offset in
                .init(date: Calendar.current.date(byAdding: .day, value: offset - 6, to: Calendar.current.startOfDay(for: now)) ?? now,
                      seconds: [720.0, 1620, 480, 2100, 1080, 1560, 1440][offset])
            }, libraryCheckedAt: now,
            shelf: ["Paper Moon", "The Quiet City", "Night Train", "Salt and Stars", "Lantern Street", "The Long Rain",
                    "Harbour Lights", "Winter Post", "The Glass Garden", "Second Summer", "Kite Season", "Last Tram Home"].enumerated().map { index, title in
                .init(sourceID: "preview", mangaID: ["paper", "city"].indices.contains(index) ? ["paper", "city"][index] : "book\(index)",
                      title: title, updateCount: [2, 1].indices.contains(index) ? [2, 1][index] : 0, binding: .ordinary)
            })
    }
}

#endif
