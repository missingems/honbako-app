@testable import Honbako
import Testing

@MainActor
struct HonbakoLocalFileImportTests {
    @Test("Local import validates the normalized series ID with spaces intact")
    func storageID() {
        let decomposed = " Cafe\u{301} Files "
        let result = LocalFileImportView.Draft.storageID(for: decomposed)
        #expect(Array(result.unicodeScalars) == Array("Café Files".unicodeScalars))
    }

    @Test("Auto selection retains the saved series ID when its title differs")
    func existingDestination() {
        let saved = SavedBooks.Series(id: "stored-key", title: "Display Title", count: 2, cover: nil)
        let selected = LocalFileImportView.Draft.existingSeries(for: "Display Title", in: [saved])
        #expect(selected?.id == "stored-key")
        #expect(selected?.title == "Display Title")
    }
}
