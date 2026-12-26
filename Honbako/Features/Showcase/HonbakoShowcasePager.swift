import SwiftUI

struct HonbakoShowcasePager: View {
    let items: [HonbakoShowcaseItem]
    var showPro: (() -> Void)?
    @Binding var current: String?
    @ObservedObject private var pro = HonbakoProStore.shared

    var body: some View {
        GeometryReader { outer in
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(items) { item in
                            page(item, size: outer.size)
                                .containerRelativeFrame(.horizontal)
                                .id(item.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $current)
                .scrollIndicators(.hidden)
                .onAppear { if let current { reader.scrollTo(current) } }
            }
        }
        .background { HonbakoPaperBackground().ignoresSafeArea() }
    }

    @ViewBuilder
    private func page(_ item: HonbakoShowcaseItem, size: CGSize) -> some View {
        if size.width > size.height * 1.15 {
            HStack(spacing: 0) {
                HonbakoShowcaseStage(item: item)
                    .frame(width: (size.width * 0.44).rounded())
                    .ignoresSafeArea(.container, edges: [.bottom, .leading])
                ScrollView { words(item) }
                    .scrollBounceBehavior(.basedOnSize)
            }
        } else {
            let hasPicture = HonbakoShowcaseStage.image(for: item) != nil
            ScrollView {
                VStack(spacing: 0) {
                    HonbakoShowcaseStage(item: item)
                        .frame(height: (size.height * (hasPicture ? 0.62 : 0.4)).rounded())
                    words(item)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
    }

    private func words(_ item: HonbakoShowcaseItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(item.title)
                .font(.title2.bold())
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(HonbakoShowcaseItem.position(of: item.id, in: items) ?? "")
            Text(item.pageText.namingThisDevice)
                .font(.body)
                .foregroundStyle(.secondary)
            if item.needsPro, let showPro, !pro.hasPro {
                Button(action: showPro) {
                    HStack(spacing: 6) {
                        Text("See Honbako Pro")
                        Image(systemName: "chevron.forward").imageScale(.small).accessibilityHidden(true)
                    }
                        .font(.body.weight(.semibold))
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(HonbakoPalette.accent)
                .accessibilityIdentifier("Honbako.Showcase.SeePro")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 560, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
    }
}

struct HonbakoShowcasePages: View {
    let title: LocalizedStringKey
    let items: [HonbakoShowcaseItem]
    var showPro: (() -> Void)?
    @State private var current: String?

    init(title: LocalizedStringKey, items: [HonbakoShowcaseItem], selected: String? = nil, showPro: (() -> Void)? = nil) {
        self.title = title
        self.items = items
        self.showPro = showPro
        _current = State(initialValue: selected ?? items.first?.id)
    }

    var body: some View {
        HonbakoShowcasePager(items: items, showPro: showPro, current: $current)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .honbakoSubtitle(HonbakoShowcaseItem.position(of: current, in: items) ?? "")
    }
}

struct HonbakoShowcaseSheet: View {
    struct Selection: Identifiable {
        let items: [HonbakoShowcaseItem]
        let selected: String
        var id: String { selected }
    }

    let title: LocalizedStringKey
    let selection: Selection
    var showPro: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HonbakoShowcasePages(title: title, items: selection.items, selected: selection.selected, showPro: showPro)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { SheetCloseButton { dismiss() } }
                }
        }
        .tint(HonbakoPalette.accent)
    }
}
