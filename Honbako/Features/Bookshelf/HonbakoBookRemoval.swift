import SwiftUI

enum HonbakoRemovalLoss {
    case downloads, files

    static func of(_ book: MangaIdentifier) async -> Self? {
        if book.sourceKey == FilesSource.key, await SavedBooks.ask({ !OwnFiles.files(of: book.mangaKey, in: $0).isEmpty }) { return .files }
        return await OfflineShelf.device.names(of: book).isEmpty ? nil : .downloads
    }

    var message: Text {
        switch self {
        case .downloads: Text("Its downloads will be deleted too.")
        case .files: Text("Its imported files will be deleted from this device too.")
        }
    }
}

private struct HonbakoBookRemoval: ViewModifier {
    @Binding var book: HonbakoBook?
    let store: HonbakoLibraryStore
    @State private var asked: (book: HonbakoBook, loss: HonbakoRemovalLoss)?

    func body(content: Content) -> some View {
        content
            .task(id: book?.id) {
                guard let book else { return }
                if let loss = await HonbakoRemovalLoss.of(book.id) { asked = (book, loss) }
                else { Task { await store.remove(book: book) } }
                self.book = nil
            }
            .alert("Remove from Library?", isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked) { asked in
                Button("Remove", role: .destructive) { Task { await store.remove(book: asked.book) } }
                Button("Cancel", role: .cancel) {}
            } message: { $0.loss.message }
    }
}

extension View {
    func honbakoRemoves(_ book: Binding<HonbakoBook?>, from store: HonbakoLibraryStore) -> some View {
        modifier(HonbakoBookRemoval(book: book, store: store))
    }
}
