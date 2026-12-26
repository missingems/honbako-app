import SwiftUI
import WidgetKit

struct HonbakoReadingTimeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: HonbakoWidgetSnapshot.timeKind, provider: HonbakoWidgetProvider()) { entry in
            HonbakoTimeWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Reading Time")
        .description("Minutes read today and over the last 7 days. Requires Honbako Pro.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
