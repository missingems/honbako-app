import HonbakoKit
import SwiftUI
import UIKit

struct HonbakoHomeSidebar: View, Equatable {
    enum Place: Hashable {
        case tab(HonbakoAppTab)
        case chip(String)
    }

    let chips: [HonbakoHomeChip]
    let selection: Place
    let notifications: Int
    let select: (Place) -> Void
    let chooseLanguage: (HonbakoHomeChip) -> Void
    let hide: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = 44

    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.selection == other.selection && one.chips == other.chips && one.notifications == other.notifications
    }

    var body: some View {
        List(selection: Binding<Place?>(get: { selection }, set: { if let place = $0 { select(place) } })) {
            rows(chips.filter { $0 == .library })
            row(.notifications, badge: notifications)
            row(.settings)
            let tags = chips.filter { $0.tagName != nil }
            if !tags.isEmpty { Section("Tags") { rows(tags) }.textCase(nil) }
            let sources = chips.filter { $0.sourceKey != nil }
            if !sources.isEmpty { Section("Sources") { rows(sources) }.textCase(nil) }
        }
        .modifier(HonbakoPadSidebar {
            Button("Hide Sidebar", systemImage: "sidebar.leading", action: hide)
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .buttonStyle(.plain)
                .hoverEffect()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityIdentifier("Honbako.Sidebar.Hide")
        })
        .accessibilityIdentifier("Honbako.Home.Sidebar")
    }

    private func rows(_ chips: [HonbakoHomeChip]) -> some View {
        ForEach(chips) { chip in
            row(chip)
                .tag(Place.chip(chip.id))
                .listRowBackground(HonbakoPadSidebarMark(isShown: isChosen(chip)))
                .listRowSeparator(.hidden)
        }
    }

    private func isChosen(_ chip: HonbakoHomeChip) -> Bool { selection == .chip(chip.id) }

    private func row(_ tab: HonbakoAppTab, badge: Int = 0) -> some View {
        Label(tab.title, systemImage: tab.systemImage)
            .badge(badge)
            .tag(Place.tab(tab))
            .listRowBackground(HonbakoPadSidebarMark(isShown: selection == .tab(tab)))
            .listRowSeparator(.hidden)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(tab.accessibilityIdentifier)
    }

    @ViewBuilder private func row(_ chip: HonbakoHomeChip) -> some View {
        if case .site(let site) = chip {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    ZStack(alignment: .leading) {
                        Text(verbatim: chip.title).lineLimit(1).fixedSize().padding(.leading, symbolWidth).hidden()
                        name(of: chip)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    languages(site, of: chip, namesOne: true)
                }
                HStack(spacing: 8) {
                    name(of: chip).frame(maxWidth: .infinity, alignment: .leading)
                    languages(site, of: chip, namesOne: false)
                }
            }
        } else {
            name(of: chip).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func name(of chip: HonbakoHomeChip) -> some View {
        Label {
            Text(verbatim: chip.title).lineLimit(textSize.isAccessibilitySize ? 2 : 1).truncationMode(chip.sourceKey == nil ? .tail : .middle)
        } icon: { Image(systemName: Self.symbol(for: chip)) }
            .accessibilityAddTraits(isChosen(chip) ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("Honbako.Home.Chip.\(chip.id)")
    }

    private func languages(_ site: HonbakoHomeSite, of chip: HonbakoHomeChip, namesOne: Bool) -> some View {
        Menu {
            ForEach(site.languages) { language in
                Toggle(isOn: Binding(get: { language.key == site.key }, set: { _ in chooseLanguage(.site(site.read(in: language))) })) {
                    Text(verbatim: language.name)
                }
            }
        } label: {
            HStack(spacing: 4) {
                if namesOne { Text(verbatim: site.language?.name ?? "").lineLimit(1) }
                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: true, vertical: false)
            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.vertical, -11)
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

let HonbakoPadSidebarWidth: CGFloat = 300

struct HonbakoPadWindow: ViewModifier {
    @Binding var isRoomy: Bool

    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            content.onGeometryChange(for: Bool.self) { $0.size.width >= 700 } action: { isRoomy = $0 }
        } else { content }
    }
}

struct HonbakoPadSidebar<Accessory: View>: ViewModifier {
    var title: LocalizedStringKey?
    var isUnderTabs = false
    @ViewBuilder let accessory: Accessory

    func body(content: Content) -> some View {
        content
            .listStyle(.sidebar)
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden)
            .contentMargins(.top, isUnderTabs ? 88 : 0, for: .scrollContent)
            .honbakoSafeAreaBar(edge: .top) {
                if !isUnderTabs {
                    HStack {
                        Spacer(minLength: 0)
                        accessory
                    }
                    .frame(height: HonbakoSystemLooks.hasGlass ? 44 : 50)
                    .overlay {
                        if let title { Text(title).font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader) }
                    }
                    .padding(.bottom, HonbakoSystemLooks.hasGlass ? 10 : 4)
                    .padding(.trailing, title == nil ? 8 : 0)
                }
            }
            .background {
                Color.primary.opacity(0.04)
                    .overlay(alignment: .trailing) { Color.primary.opacity(0.1).frame(width: 1) }
                    .ignoresSafeArea()
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .frame(width: isUnderTabs ? 280 : HonbakoPadSidebarWidth)
    }
}

private struct HonbakoReadableWidth: ViewModifier {
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .contentMargins(.horizontal, width > 720 ? (width - 680) / 2 : nil, for: .scrollContent)
    }
}

enum HonbakoPageTitlePlace {
    case centred
    case leading
    case inPage
}

extension EnvironmentValues {
    @Entry var honbakoPageTitlePlace = HonbakoPageTitlePlace.centred
}

private struct HonbakoSwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Finder { Finder() }
    func updateUIViewController(_ finder: Finder, context: Context) {}

    final class Finder: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let navigation = navigationController else { return }
            navigation.interactivePopGestureRecognizer?.delegate = Rule.shared
            if #available(iOS 26.0, *) { navigation.interactiveContentPopGestureRecognizer?.delegate = Rule.shared }
        }
    }

    private final class Rule: NSObject, UIGestureRecognizerDelegate {
        static let shared = Rule()

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let navigation = gesture.view?.next as? UINavigationController else { return false }
            return navigation.viewControllers.count > 1 && navigation.transitionCoordinator == nil
        }
    }
}

private struct HonbakoPageTitle: ViewModifier {
    let title: Text
    @Environment(\.honbakoPageTitlePlace) private var place
    @Environment(\.isPresented) private var isOpened
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .honbakoSafeAreaBar(edge: .top) {
                if place == .inPage, isOpened {
                    HStack(spacing: 0) {
                        Button("Back", systemImage: "chevron.backward") { dismiss() }
                            .labelStyle(.iconOnly)
                            .font(.title3.weight(.semibold))
                            .frame(width: 36, height: 44, alignment: .leading)
                            .contentShape(.rect)
                            .buttonStyle(.plain)
                            .hoverEffect()
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .accessibilityIdentifier("Honbako.Page.Back")
                        title.font(.title2.bold()).lineLimit(2).accessibilityAddTraits(.isHeader)
                    }
                    .frame(maxWidth: 640, alignment: .leading)
                    .padding(.horizontal, HonbakoSystemLooks.hasGlass ? 40 : 36)
                    .padding(.top, 4)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationBarBackButtonHidden(place == .inPage)
            .background { if place == .inPage, isOpened { HonbakoSwipeBack().accessibilityHidden(true) } }
            .navigationTitle(place == .inPage ? Text(verbatim: "") : title)
            .toolbarRole(place == .centred ? .automatic : .browser)
            .toolbarTitleDisplayMode(.inline)
    }
}

extension View {
    @ViewBuilder func honbakoPageTitle(_ title: Text) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            modifier(HonbakoPageTitle(title: title))
        } else {
            navigationTitle(title).toolbarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder func honbakoReadableWidth() -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad { modifier(HonbakoReadableWidth()) } else { self }
    }
}

struct HonbakoPadSidebarMark: View {
    let isShown: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.tint).opacity(isShown ? 0.16 : 0)
    }
}
