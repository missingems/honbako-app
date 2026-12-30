#if HONBAKO_APP || HONBAKO_WIDGET_EXTENSION
import SwiftUI
import WidgetKit

struct HonbakoWidgetName: View {
    let name: LocalizedStringKey
    var style = HonbakoPalette.accent

    var body: some View {
        Text(name).font(.caption.weight(.semibold)).foregroundStyle(style).lineLimit(1)
            .widgetAccentable()
    }
}

struct HonbakoWidgetProgress: View {
    let progress: Double
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(renderingMode == .fullColor ? HonbakoPalette.accent : Color.primary)
                    .frame(width: max(4, geometry.size.width * progress))
                    .widgetAccentable()
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

#endif
