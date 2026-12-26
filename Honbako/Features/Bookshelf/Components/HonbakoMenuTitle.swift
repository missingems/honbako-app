import SwiftUI

struct HonbakoMenuTitle: View {
    let title: String

    var body: some View {
        HStack(spacing: 4) {
            HonbakoCappedWidth(maxWidth: 120) { Text(verbatim: title).lineLimit(1).truncationMode(.tail) }
            Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .honbakoBarWords()
    }
}

struct HonbakoFilterMark: View {
    let isOn: Bool

    var body: some View {
        Label("Filter", systemImage: isOn ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
    }
}

private struct HonbakoGlassMenuStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .contentShape(.capsule)
            .honbakoCapsuleGlass()
    }
}

extension View {
    func honbakoGlassMenu() -> some View { buttonStyle(HonbakoGlassMenuStyle()) }

    func honbakoBarWords() -> some View {
        font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
    }
}
