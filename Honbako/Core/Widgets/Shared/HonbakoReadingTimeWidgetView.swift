#if HONBAKO_APP || HONBAKO_WIDGET_EXTENSION
import SwiftUI
import WidgetKit

struct HonbakoReadingTimeWidgetView: View {
    let snapshot: HonbakoWidgetSnapshot
    let date: Date
    var expanded = false
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        Group {
            if snapshot.hasPro(at: date) {
                if expanded {
                    HStack(spacing: 20) {
                        VStack(alignment: .leading, spacing: 0) {
                            HonbakoWidgetName(name: "Reading Time")
                            Spacer(minLength: 0)
                            today
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        week.frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        HonbakoWidgetName(name: "Reading Time").padding(.bottom, 4)
                        today
                        week.padding(.top, 10)
                    }
                }
            } else {
                HonbakoWidgetProPrompt(title: "Reading time", detail: "Minutes read today and over the last 7 days.")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(snapshot.hasPro(at: date) ? String(localized: "Reading time today: \(minutes) minutes") : String(localized: "Reading time widget. Open Honbako to enable."))
        .widgetURL(URL(string: snapshot.hasPro(at: date) ? "honbako://widget/library" : "honbako://widget/pro"))
    }

    private var minutes: Int { Int(snapshot.secondsRead(on: date) / 60) }

    private var today: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Self.length(minutes: minutes)).font(.title.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.5)
            Text("Today").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    static func length(minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(minutes < 60 ? .units(allowed: [.minutes], width: .abbreviated)
            : .units(allowed: [.hours, .minutes], width: .narrow))
    }

    private var week: some View {
        let calendar = Calendar.current
        let days = (0..<7).compactMap { offset -> HonbakoWidgetSnapshot.ReadingDay? in
            guard let day = calendar.date(byAdding: .day, value: offset - 6, to: calendar.startOfDay(for: date)) else { return nil }
            return .init(date: day, seconds: snapshot.secondsRead(on: day))
        }
        let longest = max(60, days.map(\.seconds).max() ?? 60)
        return HStack(spacing: 6) {
            ForEach(days, id: \.date) { day in
                let isToday = calendar.isDate(day.date, inSameDayAs: date)
                VStack(spacing: 4) {
                    GeometryReader { geometry in
                        Capsule()
                            .fill(isToday ? (renderingMode == .fullColor ? HonbakoPalette.accent : Color.primary) : Color.primary.opacity(0.14))
                            .frame(height: max(4, geometry.size.height * max(0, day.seconds) / longest))
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .widgetAccentable(isToday)
                    }
                    Text(calendar.veryShortWeekdaySymbols[calendar.component(.weekday, from: day.date) - 1])
                        .font(.system(size: 9, weight: isToday ? .semibold : .regular))
                        .foregroundStyle(isToday ? Color.primary : Color.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

#endif
