import SwiftUI
import WidgetKit

struct HonbakoResumeWidgetEntryView: View {
    let entry: HonbakoWidgetEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        HonbakoResumeWidgetView(snapshot: entry.snapshot, expanded: family != .systemSmall)
            .containerBackground(.background, for: .widget)
    }
}
