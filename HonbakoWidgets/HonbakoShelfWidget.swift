import SwiftUI
import WidgetKit

struct HonbakoShelfWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: HonbakoWidgetSnapshot.shelfKind, provider: HonbakoWidgetProvider(showsDays: false)) { entry in
            HonbakoShelfWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Library")
        .description("Your books on a shelf, the one you read last first.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct HonbakoShelfWidgetEntryView: View {
    let entry: HonbakoWidgetEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        HonbakoShelfWidgetView(snapshot: entry.snapshot, large: family == .systemLarge)
            .containerBackground(for: .widget) { HonbakoShelfBackdrop(snapshot: entry.snapshot) }
    }
}
