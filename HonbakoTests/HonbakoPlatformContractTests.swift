@testable import Honbako
import Foundation
import Testing

struct HonbakoPlatformContractTests {
    @Test("Cover links preserve the stored scheme and exact Documents-relative filename")
    func coverRoundTrip() throws {
        let root = URL.documentsDirectory
        let filename = "Cafe\u{301} # 100%?.png"
        let file = root.appendingPathComponent("Local").appendingPathComponent(filename)
        let link = try #require(file.documentsLink())
        #expect(link.absoluteString.hasPrefix("aidoku-image:///Local/"))
        let restored = try #require(link.documentsFile())
        let restoredName = restored.lastPathComponent
        #expect(Array(restoredName.utf8) == Array(filename.utf8))
        #expect(restored == file.standardizedFileURL)
    }

    @Test("Legacy host-form cover links stay inside Documents")
    func coverBoundaries() throws {
        let root = URL.documentsDirectory.standardizedFileURL
        let legacy = try #require(URL(string: "aidoku-image://Local/Example/cover.png"))
        #expect(legacy.documentsFile() == root.appendingPathComponent("Local/Example/cover.png"))

        let traversal = try #require(URL(string: "aidoku-image:///%2E%2E/outside.png"))
        #expect(traversal.documentsFile() == nil)
        let neighboringFolder = root.deletingLastPathComponent().appendingPathComponent(root.lastPathComponent + "-copy")
        #expect(neighboringFolder.appendingPathComponent("cover.png").documentsLink() == nil)
    }
}
