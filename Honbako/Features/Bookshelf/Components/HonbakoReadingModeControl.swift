import HonbakoKit
import SwiftUI

struct HonbakoReadingModeControl: View {
    let key: String
    @AppStorage private var saved: String?

    init(mangaID: MangaIdentifier) {
        key = ReadingMode.preferenceKey(for: mangaID)
        _saved = AppStorage(ReadingMode.preferenceKey(for: mangaID))
    }

    private var selection: String { ReadingMode.choice(saved: saved) }
    private var title: String {
        NSLocalizedString(ReadingMode.choices.first { $0.name == selection }?.title ?? "general.automatic")
    }

    var body: some View {
        Menu {
            ForEach(ReadingMode.choices, id: \.name) { choice in
                Button {
                    set(choice.name)
                } label: {
                    if selection == choice.name { Label(NSLocalizedString(choice.title), systemImage: "checkmark") }
                    else { Text(NSLocalizedString(choice.title)) }
                }
            }
        } label: {
            HStack {
                Label(NSLocalizedString("reader.readingMode"), systemImage: "arrow.left.arrow.right")
                Spacer(minLength: 8)
                Text(title).font(.subheadline).honbakoPaperInk()
                    .multilineTextAlignment(.trailing)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .accessibilityIdentifier("Honbako.Manga.ReadingMode")
        .accessibilityLabel(NSLocalizedString("reader.readingMode"))
        .accessibilityValue(title)
    }

    private func set(_ name: String) {
        saved = name == "default" ? nil : name
        NotificationCenter.default.post(name: .init(key), object: nil)
    }
}
