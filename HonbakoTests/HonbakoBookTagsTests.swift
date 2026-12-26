@testable import Honbako
import CoreData
import Foundation
import HonbakoKit
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoBookTagsTests {
    private let manager = LibraryDatabase.shared
    private let source = "tag-contract"

    private func series(_ key: String) -> MangaIdentifier { StoreContract.series(source, key) }

    @Test("Categories from an existing library show up as tags, in order, without filter groups")
    func existingCategoriesBecomeTags() throws {
        try withContractStore { store in
            let book = store.series(series("a"), inLibrary: true)
            let later = store.category("To Read", sort: 1)
            let first = store.category("Favourites", sort: 0)
            let group = store.category("Unread filter", sort: 0, group: true)
            book.libraryObject?.add(later)
            book.libraryObject?.add(first)
            book.libraryObject?.add(group)
            try store.save()

            let fresh = store.freshContext()
            #expect(fresh.tagNames == ["Favourites", "To Read"])
            #expect((fresh.book(series("a")).place?.tagNames ?? []) == ["Favourites", "To Read"],
                    "A filter group attached to the entry is not one of its tags")
        }
    }

    @Test("Creating a tag reuses one with the same name, ignoring case and spaces")
    func createDeduplicates() throws {
        try withContractStore { store in
            let made = try #require(store.context.tag(orNew: "  Manga "))
            #expect(made.title == "Manga")
            #expect(!made.group)
            let again = store.context.tag(orNew: "manga")
            #expect(again == made)
            #expect(store.context.tag(orNew: "   \n ") == nil)
            let second = try #require(store.context.tag(orNew: "Novels"))
            #expect(second.sort == made.sort + 1, "A new tag goes to the end of the list")
            #expect(store.context.tagNames == ["Manga", "Novels"])
        }
    }

    @Test("A filter group with the same title is never taken for a tag")
    func filterGroupsStayApart() throws {
        try withContractStore { store in
            let group = store.category("Shared", sort: 0, group: true)
            let tag = try #require(store.context.tag(orNew: "Shared"))
            #expect(tag != group)
            #expect(store.context.tags(named: "Shared").first == tag)
            store.context.deleteTag("Shared")
            #expect(!group.isDeleted)
            #expect(store.context.tagNames.isEmpty)
        }
    }

    @Test("A tag goes on several books at once and comes off again; books outside the library are skipped")
    func assignToSeveralBooks() throws {
        try withContractStore { store in
            store.series(series("a"), inLibrary: true)
            store.series(series("b"), inLibrary: true)
            store.series(series("c"), inLibrary: true)
            store.series(series("not-saved"))
            store.context.setTag("Holiday", to: true, on: [series("a"), series("b"), series("not-saved")])
            try store.save()
            #expect(store.storedCount("Category") == 1)
            #expect(Set(store.freshContext().shelf.filter { $0.tagNames == ["Holiday"] }.compactMap { $0.manga?.id }) == ["a", "b"])

            store.context.setTag("holiday", to: false, on: [series("a")])
            try store.save()
            #expect((store.freshContext().book(series("a")).place?.tagNames ?? []).isEmpty)
            #expect((store.freshContext().book(series("b")).place?.tagNames ?? []) == ["Holiday"])
            #expect(store.freshContext().tagNames == ["Holiday"], "An unused tag stays in the list")
        }
    }

    @Test("Renaming keeps the tag on its books, allows a change of case, and refuses a name in use")
    func rename() throws {
        try withContractStore { store in
            store.series(series("a"), inLibrary: true)
            store.context.setTag("Shonen", to: true, on: [series("a")])
            _ = store.context.tag(orNew: "Seinen")

            #expect(store.context.renameTag("Shonen", to: "seinen") == .duplicate)
            #expect(store.context.renameTag("Shonen", to: "  ") == .invalidName)
            #expect(store.context.renameTag("Missing", to: "Other") == .missing)
            #expect(store.context.renameTag("Shonen", to: "Shonen") == .unchanged)
            #expect(store.context.renameTag("shonen", to: "Shōnen") == .renamed("Shōnen"))
            #expect(store.context.renameTag("Seinen", to: "SEINEN") == .renamed("SEINEN"))
            try store.save()

            let fresh = store.freshContext()
            #expect((fresh.book(series("a")).place?.tagNames ?? []) == ["Shōnen"])
            #expect(fresh.tagNames == ["Shōnen", "SEINEN"])
            #expect(store.storedCount("Category") == 2, "Renaming changes the record in place")
        }
    }

    @Test("Deleting a tag keeps its books and renumbers the rest")
    func deleteKeepsBooks() throws {
        try withContractStore { store in
            store.series(series("a"), inLibrary: true)
            store.series(series("b"), inLibrary: true)
            store.context.setTag("One", to: true, on: [series("a"), series("b")])
            store.context.setTag("Two", to: true, on: [series("a")])
            store.context.setTag("Three", to: true, on: [series("b")])
            try store.save()

            store.context.deleteTag("ONE")
            try store.save()
            let fresh = store.freshContext()
            #expect(store.storedCount("LibraryManga") == 2)
            #expect(store.storedCount("Manga") == 2)
            #expect(fresh.tagNames == ["Two", "Three"])
            #expect(fresh.tags.map(\.sort) == [0, 1])
            #expect((fresh.book(series("a")).place?.tagNames ?? []) == ["Two"])
            #expect((fresh.book(series("b")).place?.tagNames ?? []) == ["Three"])
        }
    }

    @Test("A tag stored twice with different capitals comes off, renames and deletes as one")
    func caseVariantRows() throws {
        try withContractStore { store in
            let a = store.series(series("a"), inLibrary: true)
            let b = store.series(series("b"), inLibrary: true)
            let upper = store.category("Manga", sort: 0)
            let lower = store.category("manga", sort: 1)
            a.libraryObject?.add(upper)
            b.libraryObject?.add(lower)
            try store.save()
            #expect(store.context.tagNames == ["Manga"], "One name in the list")

            #expect(store.context.renameTag("MANGA", to: "Comics") == .renamed("Comics"))
            #expect((store.context.book(series("a")).place?.tagNames ?? []) == ["Comics"])
            #expect((store.context.book(series("b")).place?.tagNames ?? []) == ["Comics"])

            store.context.setTag("comics", to: false, on: [series("b")])
            #expect((store.context.book(series("b")).place?.tagNames ?? []).isEmpty)
            #expect((store.context.book(series("a")).place?.tagNames ?? []) == ["Comics"])

            store.context.deleteTag("Comics")
            try store.save()
            #expect(store.storedCount("Category") == 0)
        }
    }

    @Test("Reordering sets the list order, which is also each book's tag order")
    func reorder() throws {
        try withContractStore { store in
            store.series(series("a"), inLibrary: true)
            for name in ["A", "B", "C"] {
                store.context.setTag(name, to: true, on: [series("a")])
            }
            store.context.orderTags(["c", "A"])
            try store.save()
            let fresh = store.freshContext()
            #expect(fresh.tagNames == ["C", "A", "B"], "Unnamed tags follow in their old order")
            #expect((fresh.book(series("a")).place?.tagNames ?? []) == ["C", "A", "B"])
        }
    }

    @Test("The same tag made on two devices merges into one that keeps both books")
    func cloudDuplicatesMerge() throws {
        try withContractStore { store in
            let a = store.series(series("a"), inLibrary: true)
            let b = store.series(series("b"), inLibrary: true)
            let mine = store.category("Shared", sort: 0)
            let theirs = store.category("Shared", sort: 0)
            a.libraryObject?.add(mine)
            b.libraryObject?.add(theirs)
            try store.save()

            CloudDataDeduplicator.deduplicate(objectID: theirs.objectID, context: store.context)
            try store.save()
            let fresh = store.freshContext()
            #expect(store.storedCount("Category") == 1)
            #expect((fresh.book(series("a")).place?.tagNames ?? []) == ["Shared"])
            #expect((fresh.book(series("b")).place?.tagNames ?? []) == ["Shared"])
        }
    }

    @Test("Tag names are trimmed to one line and compared ignoring case")
    func names() {
        #expect(HonbakoTagName.normalized("  To\nRead  ") == "To Read")
        #expect(HonbakoTagName.normalized(" \t ") == nil)
        #expect(HonbakoTagName.normalized(String(repeating: "x", count: 200))?.count == HonbakoTagName.maximumLength)
        #expect(HonbakoTagName.matches("Manga", " manga"))
        #expect(!HonbakoTagName.matches("Manga", "Mangas"))
    }

    @Test("The shelf narrows to one tag, and a tag that is gone shows every book")
    func filtering() {
        let tagged = book("tagged", tags: ["Favourites", "Novels"])
        let other = book("other", tags: ["Novels"])
        let plain = book("plain")
        let books = [tagged, other, plain]
        #expect(books.filtered(byTag: nil).map(\.id) == books.map(\.id))
        #expect(books.filtered(byTag: "favourites").map(\.id) == [tagged.id])
        #expect(books.filtered(byTag: "Novels").map(\.id) == [tagged.id, other.id])

        let tags = ["Favourites", "Novels"]
        #expect(HonbakoLibraryTagFilter.resolved("", among: tags) == nil)
        #expect(HonbakoLibraryTagFilter.resolved("novels", among: tags) == "Novels")
        #expect(HonbakoLibraryTagFilter.resolved("Deleted", among: tags) == nil)
    }

    @Test("A tag stays chosen only while a book carries it")
    func filterNeedsABook() {
        let tags = ["Favourites", "Unused"]
        let books = [book("one", tags: ["Favourites"]), book("two")]
        #expect(HonbakoLibraryTagFilter.resolved("favourites", among: tags, books: books) == "Favourites")
        #expect(HonbakoLibraryTagFilter.resolved("Unused", among: tags, books: books) == nil)
        #expect(HonbakoLibraryTagFilter.resolved("Gone", among: tags, books: books) == nil)
        #expect(HonbakoLibraryTagFilter.resolved("", among: tags, books: books) == nil)
    }

    @Test("The shelf's tag filter follows a renamed tag and clears for a deleted one")
    func filterFollowsTag() throws {
        let suite = "honbako-tag-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = HonbakoLibraryTagFilter.storageKey

        defaults.set("Favourites", forKey: key)
        HonbakoTagPreferences.renameTag("Other", to: "Else", defaults: defaults)
        #expect(defaults.string(forKey: key) == "Favourites")
        HonbakoTagPreferences.renameTag("favourites", to: "Loved", defaults: defaults)
        #expect(defaults.string(forKey: key) == "Loved")
        HonbakoTagPreferences.removeTag("Loved", defaults: defaults)
        #expect(defaults.string(forKey: key) == "")
    }

    @Test("A book's tags survive the shelf's copies of it")
    func tagsSurviveCopies() {
        let original = book("copied", tags: ["Favourites"])
        #expect(original.updating(manga: original.manga).userTags == ["Favourites"])
        #expect(original.seriesCoverBook.userTags == ["Favourites"])
        var order = HonbakoGridOrder(defaults: nil)
        #expect(order.books(catalog: [], library: [original]).first?.userTags == ["Favourites"])
        #expect(original.updating(userTags: []).userTags.isEmpty)
    }

    private func book(_ key: String, tags: [String] = []) -> HonbakoBook {
        HonbakoBook(manga: HonbakoKit.Manga(sourceKey: source, key: key, title: key), isInLibrary: true, userTags: tags)
    }
}
