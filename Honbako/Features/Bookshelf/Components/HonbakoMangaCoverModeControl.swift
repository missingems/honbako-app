import SwiftUI

struct HonbakoMangaCoverModeControl: View {
    let mangaID: MangaIdentifier
    var isListRow = false
    let requestPro: () -> Void
    @ObservedObject private var pro = HonbakoProStore.shared
    @State private var mode: HonbakoCoverDisplayPreferences.MangaMode = .libraryDefault

    private var selection: Binding<HonbakoCoverDisplayPreferences.MangaMode> {
        Binding { mode } set: { choice in
            guard choice != .enabled || pro.hasPro else { requestPro(); return }
            HonbakoCoverDisplayPreferences.setMangaMode(choice, for: mangaID)
            mode = choice
        }
    }

    private var picker: some View {
        Picker("Cover Mode", selection: selection) {
            ForEach(HonbakoCoverDisplayPreferences.MangaMode.allCases) { Text($0.title).tag($0) }
        }
    }

    var body: some View {
        Group {
            if isListRow {
                picker.pickerStyle(.menu)
            } else {
                Menu {
                    picker.pickerStyle(.inline).labelsHidden()
                } label: {
                    HStack {
                        Label("Cover Mode", systemImage: "book.closed")
                        Spacer(minLength: 8)
                        Text(mode.title).font(.subheadline).honbakoPaperInk()
                            .multilineTextAlignment(.trailing)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityLabel("Cover Mode: \(mode.title)")
            }
        }
        .accessibilityIdentifier("Honbako.Manga.CoverMode")
        .onAppear { mode = HonbakoCoverDisplayPreferences.mangaMode(for: mangaID) }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            mode = HonbakoCoverDisplayPreferences.mangaMode(for: mangaID)
        }
    }
}
