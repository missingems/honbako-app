import SwiftUI

struct HonbakoTagsView: View {
    @ObservedObject var store: HonbakoLibraryStore
    let bookID: MangaIdentifier?
    @State private var nameRequest: HonbakoTagNameRequest?
    @State private var pendingDeletion: String?
    @State private var renameFailure: String?
    @Environment(\.dismiss) private var dismiss

    private var book: HonbakoBook? { bookID.flatMap { id in store.library.first { $0.id == id } } }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if !store.userTags.isEmpty {
                        Section {
                            ForEach(store.userTags, id: \.self, content: row)
                                .onMove { source, destination in
                                    Task { await store.moveTags(fromOffsets: source, toOffset: destination) }
                                }
                                .onDelete { pendingDeletion = $0.first.map { store.userTags[$0] } }
                        } footer: {
                            Group {
                                if bookID == nil {
                                    Text("Deleting a tag doesn’t remove its books from your library.")
                                }
                            }
                            .honbakoPaperInk()
                        }
                    }
                }
                .honbakoPaperRows()
            }
            .honbakoSheetPaper()
            .overlay {
                if store.userTags.isEmpty {
                    ContentUnavailableView {
                        Label("No Tags", systemImage: "tag")
                    } description: {
                        Text("Make tags to sort your books into your own groups, then filter your library by tag.")
                    } actions: {
                        Button("New Tag") { nameRequest = .new }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .animation(.default, value: store.userTags)
            .navigationTitle("Tags")
            .navigationBarTitleDisplayMode(.inline)
            .honbakoSubtitle(book?.title)
            .toolbar {
                if bookID == nil, !store.userTags.isEmpty {
                    ToolbarItem(placement: .topBarLeading) { EditButton() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New Tag", systemImage: "plus") { nameRequest = .new }
                        .accessibilityIdentifier("Honbako.Tags.New")
                }
                HonbakoToolbarGap()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("Honbako.Tags.Done")
                }
            }
            .honbakoTagNamePrompt($nameRequest) { request, name in submit(request, name: name) }
            .confirmationDialog(deletionTitle, isPresented: isConfirmingDeletion, titleVisibility: .visible,
                                presenting: pendingDeletion) { tag in
                Button("Delete Tag", role: .destructive) {
                    Task { await store.deleteTag(tag) }
                }
            } message: { _ in
                Text("Books with this tag stay in your library.")
            }
            .alert("Name Already Used", isPresented: isShowingRenameFailure, presenting: renameFailure) { _ in
                Button("general.ok", role: .cancel) {}
            } message: { name in
                Text("A tag named “\(name)” already exists. Choose a different name.")
            }
        }
    }

    @ViewBuilder private func row(_ tag: String) -> some View {
        let isApplied = book?.userTags.contains { HonbakoTagName.matches($0, tag) } ?? false
        Button {
            if let book { Task { await store.setTag(tag, applied: !isApplied, on: [book.id]) } }
            else if bookID == nil { nameRequest = .rename(tag) }
        } label: {
            HStack {
                Label {
                    Text(verbatim: tag).foregroundStyle(Color.primary)
                } icon: {
                    Image(systemName: "tag")
                }
                Spacer(minLength: 8)
                if bookID != nil {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.tint)
                        .opacity(isApplied ? 1 : 0)
                        .accessibilityHidden(true)
                } else {
                    Text(store.bookCount(forTag: tag), format: .number)
                        .honbakoPaperInk()
                }
            }
            .contentShape(.rect)
        }
        .accessibilityAddTraits(isApplied ? .isSelected : [])
        .accessibilityIdentifier("Honbako.Tags.Row.\(tag)")
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash") { pendingDeletion = tag }.tint(.red)
            Button("Rename", systemImage: "pencil") { nameRequest = .rename(tag) }
        }
        .contextMenu {
            Button("Rename", systemImage: "pencil") { nameRequest = .rename(tag) }
            Button("Delete Tag", systemImage: "trash", role: .destructive) { pendingDeletion = tag }
        }
    }

    private var deletionTitle: String {
        pendingDeletion.map { String(localized: "Delete “\($0)”?") } ?? ""
    }

    private var isConfirmingDeletion: Binding<Bool> {
        Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })
    }

    private var isShowingRenameFailure: Binding<Bool> {
        Binding(get: { renameFailure != nil }, set: { if !$0 { renameFailure = nil } })
    }

    private func submit(_ request: HonbakoTagNameRequest, name: String) {
        switch request.kind {
        case .new:
            let ids = bookID.map { [$0] } ?? []
            Task { await store.createTag(name, applyingTo: ids) }
        case .rename(let tag):
            Task {
                if case .duplicate = await store.renameTag(tag, to: name) {
                    renameFailure = HonbakoTagName.normalized(name)
                }
            }
        }
    }
}

struct HonbakoTagNameRequest: Identifiable {
    enum Kind: Equatable {
        case new
        case rename(String)
    }

    let id = UUID()
    let kind: Kind

    static var new: Self { Self(kind: .new) }
    static func rename(_ tag: String) -> Self { Self(kind: .rename(tag)) }
}

private struct HonbakoTagNamePrompt: ViewModifier {
    @Binding var request: HonbakoTagNameRequest?
    let submit: (HonbakoTagNameRequest, String) -> Void
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .alert(title, isPresented: isPresented, presenting: request) { request in
                TextField("Tag Name", text: $name)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .accessibilityIdentifier("Honbako.Tags.Name")
                Button("Cancel", role: .cancel) {}
                Button(request.kind == .new ? "Add" : "Rename") {
                    submit(request, name)
                }
                .disabled(HonbakoTagName.normalized(name) == nil)
            } message: { request in
                switch request.kind {
                case .new: Text("Enter a name for this tag.")
                case .rename: Text("Books with this tag keep it under the new name.")
                }
            }
            .onChange(of: request?.id, initial: true) {
                if case .rename(let tag) = request?.kind { name = tag } else { name = "" }
            }
    }

    private var title: LocalizedStringKey {
        request?.kind == .new ? "New Tag" : "Rename Tag"
    }

    private var isPresented: Binding<Bool> {
        Binding(get: { request != nil }, set: { if !$0 { request = nil } })
    }
}

extension View {
    func honbakoTagNamePrompt(_ request: Binding<HonbakoTagNameRequest?>,
                              submit: @escaping (HonbakoTagNameRequest, String) -> Void) -> some View {
        modifier(HonbakoTagNamePrompt(request: request, submit: submit))
    }
}
