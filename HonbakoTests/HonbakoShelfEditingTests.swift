@testable import Honbako
import HonbakoKit
import Testing

@Suite("Editing the shelf")
@MainActor
struct HonbakoShelfEditingTests {
    private func book(_ key: String) -> HonbakoBook {
        HonbakoBook(manga: Manga(sourceKey: "a", key: key, title: key), isInLibrary: true)
    }

    @Test("Books are chosen while the shelf is edited, and forgotten when that ends")
    func choosing() {
        let editing = HonbakoShelfEditing(), one = book("1"), two = book("2")
        #expect(editing.isChosen(one.id) == nil)
        editing.start()
        #expect(editing.isChosen(one.id) == false)
        editing.toggle(one.id)
        editing.toggle(two.id)
        editing.toggle(two.id)
        #expect(editing.isChosen(one.id) == true && editing.chosen == [one.id])
        editing.end()
        #expect(editing.chosen.isEmpty && editing.isChosen(one.id) == nil)
    }

    @Test("A book that a filter takes out of sight isn't removed with the others")
    func outOfSight() {
        let editing = HonbakoShelfEditing(), one = book("1"), two = book("2")
        editing.start()
        editing.toggle(one.id)
        editing.toggle(two.id)
        editing.keep([two])
        #expect(editing.chosen == [two.id])
    }

    @Test("The small title stands between the buttons only where it takes none of them away")
    func row() {
        #expect(HonbakoShelfRow.fits(title: "Library", width: 375, words: ["Edit", "Done"]))
        #expect(!HonbakoShelfRow.fits(title: "Bibliothèque", width: 375, words: ["Modifier", "OK"]))
        #expect(HonbakoShelfRow.fits(title: "Bibliothèque", width: 440, words: ["Modifier", "OK"]))
    }
}
