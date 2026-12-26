import SwiftUI
import WidgetKit

struct HonbakoChapterUpdatesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: HonbakoWidgetSnapshot.updatesKind, provider: HonbakoWidgetProvider()) { entry in
            HonbakoUpdatesWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("New Chapters")
        .description("New chapters in your library. Requires Honbako Pro.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}
