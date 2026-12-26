import SwiftUI

struct HonbakoBookInformationView: View {
    let book: HonbakoBook
    let isSaved: Bool
    let isOpening: Bool
    let isUpdatingLibrary: Bool
    let hasUnfinishedBookmark: Bool
    let error: String?
    let openReader: () -> Void
    let toggleLibrary: () -> Void
    var editTags: (() -> Void)?

    @State private var showingCoverPro = false

    private var hasBookmark: Bool { book.chapterLabel != nil || book.pageLabel != nil }
    private var readingAction: LocalizedStringKey {
        if hasUnfinishedBookmark { return "Open bookmark" }
        return book.lastRead == nil ? "Read" : "Continue reading"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if hasBookmark {
                Text([book.chapterLabel, book.pageLabel].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: openReader) {
                HStack(spacing: 8) {
                    if isOpening { ProgressView() }
                    Text(readingAction)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .honbakoActionTint()
            .foregroundStyle(HonbakoPalette.onAction)
            .controlSize(.large)
            .disabled(isOpening || isUpdatingLibrary)
            .accessibilityIdentifier("HonbakoReadBook")
            Button(action: toggleLibrary) {
                HStack(spacing: 8) {
                    if isUpdatingLibrary { ProgressView() }
                    Label(isSaved ? "Remove from Reading" : "Add to Reading",
                          systemImage: isSaved ? "checkmark" : "plus")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(isOpening || isUpdatingLibrary)
            if let editTags, isSaved {
                Button(action: editTags) {
                    HStack(spacing: 8) {
                        Label("Tags", systemImage: book.userTags.isEmpty ? "tag" : "tag.fill")
                            .layoutPriority(1)
                        Spacer(minLength: 8)
                        Group {
                            if book.userTags.isEmpty { Text("Add Tags") }
                            else { Text(verbatim: book.userTags.joined(separator: ", ")) }
                        }
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("Honbako.Book.Tags")
            }
            if book.formats != [.epub] {
                HonbakoReadingModeControl(mangaID: book.id)
            }
            if HonbakoDeviceModel.isPhoneDuo {
                HonbakoMangaCoverModeControl(mangaID: book.id, requestPro: { showingCoverPro = true })
            }
            if let error {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("HonbakoReadingError")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $showingCoverPro) { HonbakoProView(feature: .coverDisplay) }
    }
}
