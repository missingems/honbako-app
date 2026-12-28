import SwiftUI

@MainActor @Observable final class HonbakoShelfEditing {
    private(set) var isOn = false
    private(set) var chosen: Set<MangaIdentifier> = []

    func start() { isOn = true }

    func end() {
        guard isOn else { return }
        isOn = false
        chosen = []
    }

    func toggle(_ book: MangaIdentifier) {
        if chosen.remove(book) == nil { chosen.insert(book) }
    }

    func keep(_ shown: [HonbakoBook]) {
        guard !chosen.isEmpty else { return }
        let left = chosen.intersection(shown.map(\.id))
        if left != chosen { chosen = left }
    }

    func isChosen(_ book: MangaIdentifier) -> Bool? { isOn ? chosen.contains(book) : nil }
}

struct HonbakoShelfEditButton: View {
    let editing: HonbakoShelfEditing
    let isSymbol: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { editing.isOn ? editing.end() : editing.start() }
        } label: {
            if isSymbol {
                Label(editing.isOn ? "Done" : "Edit", systemImage: editing.isOn ? "checkmark" : "pencil")
            } else {
                Text(editing.isOn ? "Done" : "Edit")
            }
        }
        .fontWeight(editing.isOn && !isSymbol ? .semibold : nil)
        .tint(Color.primary)
        .accessibilityIdentifier("Honbako.Library.Edit")
    }
}

enum HonbakoShelfRow {
    static func fits(title: String, width: CGFloat, words: [String] = [String(localized: "Edit"), String(localized: "Done")]) -> Bool {
        func wide(_ text: String) -> CGFloat {
            ceil((text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 17, weight: .semibold)]).width)
        }
        return wide(title) + (words.map(wide).max() ?? 0) + 31 + 202 <= width
    }
}

struct HonbakoShelfChoice: View {
    let isChosen: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Color.black.opacity(isChosen ? 0.3 : 0)
                .contentShape(.rect)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 25, weight: .medium))
                        .foregroundStyle(.white, isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
                        .background(Circle().fill(.black.opacity(isChosen ? 0 : 0.25)).padding(1))
                        .shadow(color: .black.opacity(0.35), radius: 2)
                        .padding(7)
                }
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)
    }
}

struct HonbakoShelfRemoveButton: View {
    let editing: HonbakoShelfEditing
    let store: HonbakoLibraryStore
    @State private var asked: Question?

    private struct Question {
        let books: [HonbakoBook]
        let message: Text?
    }

    var body: some View {
        let count = editing.chosen.count
        Button(role: .destructive, action: ask) {
            HStack(spacing: 8) {
                Image(systemName: "trash").accessibilityHidden(true)
                Text("Remove from Library")
                if count > 0 { Text(verbatim: "(\(count.formatted()))").monospacedDigit() }
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(count > 0 ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 20)
            .frame(minHeight: 48)
            .background(count > 0 ? AnyShapeStyle(.red) : AnyShapeStyle(.thickMaterial), in: .capsule)
            .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .disabled(count == 0)
        .padding(.bottom, 12)
        .accessibilityIdentifier("Honbako.Library.RemoveChosen")
        .alert(title, isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked) { asked in
            Button("Remove", role: .destructive) {
                withAnimation(.easeInOut(duration: 0.2)) { editing.end() }
                Task { await store.remove(books: asked.books) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { $0.message }
    }

    private var title: String {
        guard let asked, asked.books.count > 1 else { return String(localized: "Remove from Library?") }
        return String(localized: "Remove \(asked.books.count) Books from Library?")
    }

    private func ask() {
        let books = store.library.filter { editing.chosen.contains($0.id) }
        guard !books.isEmpty else { return }
        Task {
            var loss: HonbakoRemovalLoss?
            for book in books where loss == nil { loss = await HonbakoRemovalLoss.of(book.id) }
            guard editing.isOn else { return }
            asked = .init(books: books, message: books.count == 1 ? loss?.message
                : loss.map { _ in Text("Their downloads and imported files will be deleted from this device too.") })
        }
    }
}
