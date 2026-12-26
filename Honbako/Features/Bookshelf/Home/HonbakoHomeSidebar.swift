import HonbakoKit
import SwiftUI

struct HonbakoHomeSidebar: View, Equatable {
    let chips: [HonbakoHomeChip]
    let selectionID: String
    let select: (HonbakoHomeChip) -> Void

    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.selectionID == other.selectionID && one.chips == other.chips
    }

    var body: some View {
        List(selection: Binding<String?>(get: { selectionID }, set: { id in
            if let chip = chips.first(where: { $0.id == id }) { select(chip) }
        })) {
            rows(chips.filter { $0 == .library })
            let tags = chips.filter { $0.tagName != nil }
            if !tags.isEmpty { Section("Tags") { rows(tags) }.textCase(nil) }
            let sources = chips.filter { $0.sourceKey != nil }
            if !sources.isEmpty { Section("Sources") { rows(sources) }.textCase(nil) }
        }
        .modifier(HonbakoPadSidebar(isUnderBar: true) { Color.clear })
        .accessibilityIdentifier("Honbako.Home.Sidebar")
    }

    private func rows(_ chips: [HonbakoHomeChip]) -> some View {
        ForEach(chips) { chip in
            row(chip)
                .tag(chip.id)
                .listRowBackground(HonbakoPadSidebarMark(isShown: chip.id == selectionID))
                .listRowSeparator(.hidden)
        }
    }

    private func row(_ chip: HonbakoHomeChip) -> some View {
        HStack(spacing: 8) {
            Label {
                Text(verbatim: chip.title).lineLimit(1).truncationMode(chip.sourceKey == nil ? .tail : .middle)
            } icon: { Image(systemName: Self.symbol(for: chip)) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(chip.id == selectionID ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("Honbako.Home.Chip.\(chip.id)")
            if case .site(let site) = chip { languages(site, of: chip) }
        }
    }

    private func languages(_ site: HonbakoHomeSite, of chip: HonbakoHomeChip) -> some View {
        Menu {
            ForEach(site.languages) { language in
                Toggle(isOn: Binding(get: { language.key == site.key }, set: { _ in select(.site(site.read(in: language))) })) {
                    Text(verbatim: language.name)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: site.language?.name ?? "").lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 110, minHeight: 44, alignment: .trailing)
            .fixedSize(horizontal: true, vertical: false)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Language")
        .accessibilityValue(Text(verbatim: site.language?.name ?? ""))
        .accessibilityIdentifier("Honbako.Home.Language.\(chip.id)")
    }

    static func symbol(for chip: HonbakoHomeChip) -> String {
        switch chip {
        case .library: "books.vertical"
        case .tag: "tag"
        case .site: "globe"
        case .source(let key, _): isSite(key) ? "globe" : "externaldrive"
        }
    }

    private static func isSite(_ key: String) -> Bool {
        #if HONBAKO_JAVA_EXTENSIONS
        if JavaExtensionSources.isJavaKey(key) { return true }
        #endif
        return SuwayomiExtensionSources.isExtensionKey(key)
    }
}

struct HonbakoBesideSidebar: ViewModifier {
    let sidebar: HonbakoHomeSidebar?

    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            HStack(spacing: 0) {
                sidebar?.equatable()
                content
            }
        } else { content }
    }
}

struct HonbakoPadSidebar<Paper: View>: ViewModifier {
    var isUnderBar = false
    @ViewBuilder let paper: Paper

    func body(content: Content) -> some View {
        content
            .listStyle(.sidebar)
            .listSectionSpacing(.compact)
            .contentMargins(.top, isUnderBar ? (HonbakoSystemLooks.hasGlass ? 34 : 23) : 88, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .background {
                paper.overlay(Color.primary.opacity(0.04))
                    .overlay(alignment: .trailing) { Color.primary.opacity(0.1).frame(width: 1) }
                    .ignoresSafeArea()
            }
            .frame(width: 300)
    }
}

struct HonbakoPadSidebarMark: View {
    let isShown: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.tint).opacity(isShown ? 0.16 : 0)
    }
}
