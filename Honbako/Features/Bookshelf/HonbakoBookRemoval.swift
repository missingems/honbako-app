import SwiftUI

private struct HonbakoBookRemoval: ViewModifier {
    @Binding var book: HonbakoBook?
    let store: HonbakoLibraryStore
    @State private var asked: HonbakoBook?

    func body(content: Content) -> some View {
        content
            .task(id: book?.id) {
                guard let book else { return }
                if await !OfflineShelf.device.names(of: book.id).isEmpty { asked = book }
                else { Task { await store.remove(book: book) } }
                self.book = nil
            }
            .alert("Remove from Library?", isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked) { book in
                Button("Remove", role: .destructive) { Task { await store.remove(book: book) } }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("Its downloads will be deleted too.") }
    }
}

extension View {
    func honbakoRemoves(_ book: Binding<HonbakoBook?>, from store: HonbakoLibraryStore) -> some View {
        modifier(HonbakoBookRemoval(book: book, store: store))
    }
}
