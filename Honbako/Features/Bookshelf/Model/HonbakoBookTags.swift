import SwiftUI

enum HonbakoLibraryTagFilter {
    static let storageKey = "Honbako.Library.tagFilter"

    static func resolved(_ choice: String, among tags: [String]) -> String? {
        guard !choice.isEmpty else { return nil }
        return tags.first { HonbakoTagName.matches($0, choice) }
    }

    static func resolved(_ choice: String, among tags: [String], books: [HonbakoBook]) -> String? {
        guard let tag = resolved(choice, among: tags),
              books.contains(where: { $0.userTags.contains { HonbakoTagName.matches($0, tag) } }) else { return nil }
        return tag
    }
}

extension Array where Element == HonbakoBook {
    func filtered(byTag tag: String?) -> [HonbakoBook] {
        guard let tag else { return self }
        return filter { book in book.userTags.contains { HonbakoTagName.matches($0, tag) } }
    }
}

enum HonbakoTagPreferences {
    static func renameTag(_ tag: String, to name: String, defaults: UserDefaults = .standard) {
        if let choice = defaults.string(forKey: HonbakoLibraryTagFilter.storageKey), HonbakoTagName.matches(choice, tag) {
            defaults.set(name, forKey: HonbakoLibraryTagFilter.storageKey)
        }
    }

    static func removeTag(_ tag: String, defaults: UserDefaults = .standard) {
        if let choice = defaults.string(forKey: HonbakoLibraryTagFilter.storageKey), HonbakoTagName.matches(choice, tag) {
            defaults.set("", forKey: HonbakoLibraryTagFilter.storageKey)
        }
    }
}

struct HonbakoBookTagging {
    let tags: [String]
    let setTag: (String, Bool, HonbakoBook) -> Void
    let newTag: (HonbakoBook) -> Void
    let editTags: (HonbakoBook) -> Void
}

private struct HonbakoBookTaggingKey: EnvironmentKey {
    static let defaultValue: HonbakoBookTagging? = nil
}

extension EnvironmentValues {
    var honbakoBookTagging: HonbakoBookTagging? {
        get { self[HonbakoBookTaggingKey.self] }
        set { self[HonbakoBookTaggingKey.self] = newValue }
    }
}

struct HonbakoBookTagsMenu: View {
    let book: HonbakoBook
    let tagging: HonbakoBookTagging

    var body: some View {
        Menu {
            ForEach(tagging.tags, id: \.self) { tag in
                Toggle(isOn: Binding(
                    get: { book.userTags.contains { HonbakoTagName.matches($0, tag) } },
                    set: { tagging.setTag(tag, $0, book) }
                )) {
                    Text(verbatim: tag)
                }
            }
            if !tagging.tags.isEmpty { Divider() }
            Button("New Tag…", systemImage: "plus") { tagging.newTag(book) }
        } label: {
            Label("Tags", systemImage: book.userTags.isEmpty ? "tag" : "tag.fill")
        }
    }
}
