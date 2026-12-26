import SwiftUI

struct HonbakoSearchLanguageDetailsView: View {
    let info: HonbakoSearchLanguageInfo
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        ForEach(info.codes, id: \.self) { code in
                            Text(SourceLanguage.displayName(for: code))
                        }
                    } footer: {
                        Group {
                            Text(info.scope == .chapters
                                ? String(localized: "Languages with known chapters for this title. Chapter coverage can vary.")
                                : String(localized: "Languages advertised by this source. Chapter languages for this title have not been confirmed."))
                        }
                        .honbakoPaperInk()
                    }
                }
                .honbakoPaperRows()
            }
            .honbakoSheetPaper()
            .navigationTitle(info.scope == .chapters ? String(localized: "Chapter Languages") : String(localized: "Source Languages"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton { dismiss() }
                }
            }
        }
        .frame(idealWidth: 340, idealHeight: 420)
        .presentationDetents([.medium, .large])
    }
}
