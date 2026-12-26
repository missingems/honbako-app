import SwiftUI

struct HonbakoLibraryEmptyView: View {
    let hasHiddenFinishedBooks: Bool
    let showFinished: () -> Void
    let findBooks: () -> Void
    var importBooks: ((HonbakoImportPlace) -> Void)?

    private var detail: LocalizedStringKey {
        if hasHiddenFinishedBooks { return "Honbako.Library.Hidden.Detail" }
        return importBooks == nil ? "Honbako.Library.Empty.Detail" : HonbakoWelcomeFeature.libraryDetail
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: hasHiddenFinishedBooks ? "checkmark.circle" : "books.vertical")
                .font(.honbakoBigSymbol)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(LocalizedStringKey(hasHiddenFinishedBooks ? "Honbako.Library.Hidden.Title" : "Honbako.Library.Empty.Title"))
                    .font(.title2.bold())
                Text(detail)
                    .foregroundStyle(.secondary)
            }
            if hasHiddenFinishedBooks {
                Button("Honbako.Library.ShowFinished", action: showFinished).honbakoPageButton()
            } else if let importBooks {
                HonbakoImportMenu(choose: importBooks)
            } else {
                Button("Honbako.Library.FindBooks", action: findBooks).honbakoPageButton()
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Honbako.Library.Empty")
    }
}
