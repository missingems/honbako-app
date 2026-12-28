import SwiftUI

struct HonbakoImportedFilesView: View {
    @State private var books: [SavedBooks.OnDevice]?
    @State private var deleting: HonbakoFileDeletion?

    var body: some View {
        List {
            if let books, !books.isEmpty {
                Section {
                    ForEach(books) { book in
                        row(book)
                            .honbakoOffersDeletion { deleting = .init(book: book) }
                            .accessibilityIdentifier("Honbako.ImportedFiles.\(book.id)")
                    }
                    .onDelete { deleting = $0.first.map { .init(book: books[$0]) } }
                } footer: {
                    Text("\(books.reduce(0) { $0 + $1.size }.formatted(.byteCount(style: .file))) in total")
                }
                .honbakoPaperRows()
            }
        }
        .overlay {
            if books?.isEmpty == true {
                ContentUnavailableView("No Imported Files", systemImage: "folder", description: Text("Books you import from Files show up here."))
            }
        }
        .honbakoPaperListBackground()
        .honbakoPageTitle(Text("Imported Files"))
        .toolbar { if books?.isEmpty == false { ToolbarItem(placement: .topBarTrailing) { EditButton() } } }
        .honbakoAsksToDelete($deleting)
        .task { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: .shelfChanged)) { _ in Task { await reload() } }
    }

    @ViewBuilder private func row(_ book: SavedBooks.OnDevice) -> some View {
        if book.files.count > 1 {
            NavigationLink { HonbakoImportedBookView(books: $books, id: book.id) } label: { label(book) }
        } else {
            label(book)
        }
    }

    private func label(_ book: SavedBooks.OnDevice) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: book.title)
            Text(verbatim: facts(of: book).joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func facts(of book: SavedBooks.OnDevice) -> [String] {
        var facts = [book.size.formatted(.byteCount(style: .file))]
        if book.files.count > 1 { facts.insert(String(localized: "\(book.files.count) files"), at: 0) }
        if !book.isOnShelf { facts.append(String(localized: "Not in Library")) }
        return facts
    }

    private func reload() async {
        await OwnFiles.shared.look()
        books = await SavedBooks.ask { $0.onDevice() }
    }
}

private struct HonbakoImportedBookView: View {
    @Binding var books: [SavedBooks.OnDevice]?
    let id: String
    @State private var deleting: HonbakoFileDeletion?
    @Environment(\.dismiss) private var dismiss

    private var book: SavedBooks.OnDevice? { books?.first { $0.id == id } }

    var body: some View {
        List {
            if let book {
                Section {
                    ForEach(book.files) { file in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: file.name)
                            Text(file.size, format: .byteCount(style: .file)).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .honbakoOffersDeletion { deleting = .init(book: book, file: file) }
                    }
                    .onDelete { deleting = $0.first.map { .init(book: book, file: book.files[$0]) } }
                }
                .honbakoPaperRows()
            }
        }
        .honbakoPaperListBackground()
        .honbakoPageTitle(Text(verbatim: book?.title ?? ""))
        .toolbar { ToolbarItem(placement: .topBarTrailing) { EditButton() } }
        .honbakoAsksToDelete($deleting)
        .onChange(of: book == nil) { _, isGone in if isGone { dismiss() } }
    }
}

struct HonbakoFileDeletion {
    let book: SavedBooks.OnDevice
    var file: SavedBooks.OnDevice.File?

    var name: String { file?.name ?? book.title }
    var takesBookOffShelf: Bool { book.isOnShelf && (file == nil || book.files.count == 1) }

    func carryOut() async -> Bool {
        let going = Set((file.map { [$0] } ?? book.files).map(\.url))
        await OwnFiles.shared.look()
        let rest = await SavedBooks.ask { [id = book.id, shown = Set(going.map(\.path))] in
            OwnFiles.files(of: id, in: $0).filter { !shown.contains($0.standardizedFileURL.path) }
        }
        if rest.isEmpty { return await OwnFiles.discard(book.id) }
        let isGone = await OwnFiles.shared.delete(book.id, only: going)
        await MainActor.run { NotificationCenter.default.post(name: .shelfChanged, object: nil) }
        return isGone
    }
}

private struct HonbakoDeletionQuestion: ViewModifier {
    @Binding var deleting: HonbakoFileDeletion?
    @State private var failed = false

    func body(content: Content) -> some View {
        content
            .alert(deleting.map { String(localized: "Delete “\($0.name)”?") } ?? "",
                   isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { chosen in
                Button("Delete", role: .destructive) { Task { failed = await !chosen.carryOut() } }
                Button("Cancel", role: .cancel) {}
            } message: { chosen in
                Text(chosen.takesBookOffShelf ? "It will be deleted from this device and removed from your library."
                    : "It will be deleted from this device.")
            }
            .alert("Couldn’t Delete File", isPresented: $failed) { Button("general.ok", role: .cancel) {} }
    }
}

private extension View {
    func honbakoAsksToDelete(_ deleting: Binding<HonbakoFileDeletion?>) -> some View { modifier(HonbakoDeletionQuestion(deleting: deleting)) }

    func honbakoOffersDeletion(_ delete: @escaping () -> Void) -> some View {
        swipeActions { Button("Delete", systemImage: "trash", action: delete).tint(.red) }
            .contextMenu { Button("Delete", systemImage: "trash", role: .destructive, action: delete) }
    }
}
