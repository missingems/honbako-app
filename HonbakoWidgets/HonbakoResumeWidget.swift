import SwiftUI
import WidgetKit

struct HonbakoResumeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: HonbakoWidgetSnapshot.resumeKind, provider: HonbakoWidgetProvider()) { entry in
            HonbakoResumeWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Continue Reading")
        .description("Continue the book you last read.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}
