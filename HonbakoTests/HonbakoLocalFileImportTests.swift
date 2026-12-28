import Foundation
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

    @Test("A whole volume isn't called its first chapter too", arguments: [
        ("Paper Boats v03.cbz", "3", ""), ("Paper Boats c012.cbz", "", "12"), ("Paper Boats v02 c007.cbz", "2", "7"), ("Paper Boats.cbz", "", "1")
    ])
    func numbers(name: String, volume: String, chapter: String) {
        let file = PickedFile(url: URL(filePath: "/tmp/" + name), kind: .cbz, pageCount: 1, pictures: [], details: nil, isText: false)
        let draft = LocalFileImportView.Draft(file: file)
        #expect(draft.volume == volume && draft.chapter == chapter && draft.seriesTitle == "Paper Boats")
    }

    @Test("A RAR called CBZ is told from a file that is broken")
    func refusal() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let rar = folder.appending(path: "a.cbz"), broken = folder.appending(path: "b.cbz")
        try Data("Rar!\u{1A}\u{7}".utf8).write(to: rar)
        try Data("PK".utf8).write(to: broken)
        #expect(PickedFile.refusal(of: rar) == NSLocalizedString("import.failed.rar", comment: ""))
        #expect(PickedFile.refusal(of: broken) == NSLocalizedString("import.failed.message", comment: ""))
    }

    @Test("Only the system's copies are deleted, and only old ones without being asked")
    func inbox() throws {
        let inbox = OwnFiles.inbox
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let copy = inbox.appending(path: "\(UUID().uuidString).cbz"), other = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).cbz")
        for file in [copy, other] { try Data("x".utf8).write(to: file) }
        defer { for file in [copy, other] { try? FileManager.default.removeItem(at: file) } }
        OwnFiles.clearInbox()
        #expect(FileManager.default.fileExists(atPath: copy.path))
        OwnFiles.drop(other)
        #expect(FileManager.default.fileExists(atPath: other.path))
        OwnFiles.clearInbox(now: .now + 7200)
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }
}
