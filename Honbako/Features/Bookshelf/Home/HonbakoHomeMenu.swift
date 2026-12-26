import SwiftUI

struct HonbakoHomeMenu: View, Equatable {
    let chips: [HonbakoHomeChip]
    let chosen: HonbakoHomeChip
    var room: CGFloat = .infinity
    let select: (HonbakoHomeChip) -> Void
    @ScaledMetric(relativeTo: .body) private var longestTitle: CGFloat = 130

    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.chosen == other.chosen && one.chips == other.chips && one.room == other.room
    }

    var body: some View {
        Menu {
            rows(chips.filter { $0 == .library })
            let tags = chips.filter { $0.tagName != nil }
            if !tags.isEmpty { Section("Tags") { rows(tags) } }
            let sources = chips.filter { $0.sourceKey != nil }
            if !sources.isEmpty { Section("Sources") { rows(sources) } }
        } label: {
            HStack(spacing: 5) {
                if room < 60 {
                    Image(systemName: HonbakoHomeSidebar.symbol(for: chosen))
                } else {
                    HonbakoCappedWidth(maxWidth: min(longestTitle, room)) {
                        Text(verbatim: chosen.gridTitle).lineLimit(1).truncationMode(chosen.sourceKey == nil ? .tail : .middle)
                    }
                    .fontWeight(.semibold)
                }
                Image(systemName: "chevron.down").font(.caption.weight(.bold))
            }
            .padding(.horizontal, 6)
            .foregroundStyle(Color.primary)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .menuOrder(.fixed)
        .accessibilityLabel(Text(verbatim: chosen.gridTitle))
        .accessibilityHint(chips.contains { $0.tagName != nil } ? Text("Library, Tags and Sources") : Text("Library and Sources"))
        .accessibilityIdentifier("Honbako.Home.Menu")
    }

    private func rows(_ chips: [HonbakoHomeChip]) -> some View {
        ForEach(chips) { chip in
            if case .site(let site) = chip {
                Menu {
                    ForEach(site.languages) { language in
                        let read = HonbakoHomeChip.site(site.read(in: language))
                        row(read, named: language.name, isChosen: isChosen(chip) && language.key == site.key)
                    }
                } label: { label(chip) }
            } else {
                Toggle(isOn: Binding(get: { isChosen(chip) }, set: { _ in select(chip) })) { label(chip) }
            }
        }
    }

    private func row(_ chip: HonbakoHomeChip, named name: String, isChosen: Bool) -> some View {
        Toggle(isOn: Binding(get: { isChosen }, set: { _ in select(chip) })) { Text(verbatim: name) }
    }

    private func label(_ chip: HonbakoHomeChip) -> some View {
        Label { Text(verbatim: chip.title) } icon: { Image(systemName: HonbakoHomeSidebar.symbol(for: chip)) }
    }

    private func isChosen(_ chip: HonbakoHomeChip) -> Bool { chip.id == chosen.id }
}

struct HonbakoShowSidebarButton: View {
    let show: () -> Void

    var body: some View {
        Button("Show Sidebar", systemImage: "sidebar.leading", action: show)
            .tint(Color.primary)
            .accessibilityIdentifier("Honbako.Sidebar.Show")
    }

    func standingAlone() -> some View {
        Button("Show Sidebar", systemImage: "sidebar.leading", action: show)
            .labelStyle(.iconOnly)
            .font(.title3)
            .frame(width: 44, height: HonbakoSystemLooks.hasGlass ? 44 : 50)
            .contentShape(.circle)
            .buttonStyle(.plain)
            .modifier(Glass())
            .hoverEffect()
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.leading, 10)
            .modifier(WindowControls())
            .accessibilityIdentifier("Honbako.Sidebar.Show")
    }

    private struct WindowControls: ViewModifier {
        func body(content: Content) -> some View {
            if #available(iOS 26.0, *) { content.containerCornerOffset(.leading) } else { content }
        }
    }

    private struct Glass: ViewModifier {
        func body(content: Content) -> some View {
            if HonbakoSystemLooks.hasGlass { content.honbakoCapsuleGlass() } else { content }
        }
    }
}
