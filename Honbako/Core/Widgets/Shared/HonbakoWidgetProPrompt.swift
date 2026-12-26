#if HONBAKO_APP || HONBAKO_WIDGET_EXTENSION
import SwiftUI

struct HonbakoWidgetProPrompt: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HonbakoWidgetName(name: "Honbako Pro")
            Spacer(minLength: 0)
            Text(title).font(.headline)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

#endif
