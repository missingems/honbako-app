import SwiftUI

struct HonbakoWhatsNewSheet: View {
    let entry: HonbakoChangelog
    @State private var showingPro = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HonbakoShowcasePages(title: "What’s New", items: entry.showcaseItems, showPro: { showingPro = true })
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCloseButton { dismiss() }
                            .accessibilityIdentifier("Honbako.WhatsNew.Close")
                    }
                }
        }
        .tint(HonbakoPalette.accent)
        .sheet(isPresented: $showingPro) { HonbakoProView(feature: nil) }
        .accessibilityIdentifier("Honbako.WhatsNew.Sheet")
    }
}

struct HonbakoWhatsNewListView: View {
    var changelog = HonbakoChangelog.all()
    @State private var shown: HonbakoShowcaseSheet.Selection?
    @State private var showingPro = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(changelog) { entry in
                    Text("Version \(entry.version)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .accessibilityAddTraits(.isHeader)
                    let items = entry.showcaseItems
                    HonbakoShowcaseCard(items: items) { item in
                        shown = .init(items: items, selected: item.id)
                    }
                }
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
        }
        .honbakoScrollsShowcaseRows()
        .background { HonbakoPaperBackground().ignoresSafeArea() }
        .navigationTitle("What’s New")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shown) { selection in
            HonbakoShowcaseSheet(title: "What’s New", selection: selection, showPro: { showingPro = true })
                .sheet(isPresented: $showingPro) { HonbakoProView(feature: nil) }
        }
    }
}
