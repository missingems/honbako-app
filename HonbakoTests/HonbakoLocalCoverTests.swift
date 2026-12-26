@testable import Honbako
import Foundation
import Testing
import ZIPFoundation

@Suite struct HonbakoLocalCoverTests {
    @Test("An imported archive's first page becomes the cover, even inside a volume folder")
    func firstPageBecomesCover() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = root.appendingPathComponent("staging", isDirectory: true)
        let series = root.appendingPathComponent("series", isDirectory: true)
        let firstPage = Data("first page".utf8)
        try write(firstPage, to: staging.appendingPathComponent("Vol 1/001.JPG"))
        try write(Data("second page".utf8), to: staging.appendingPathComponent("Vol 1/002.png"))
        try write(Data("resource fork".utf8), to: staging.appendingPathComponent("__MACOSX/Vol 1/._000.jpg"))
        try write(Data("<ComicInfo/>".utf8), to: staging.appendingPathComponent("ComicInfo.xml"))
        try FileManager.default.createDirectory(at: series, withIntermediateDirectories: true)

        let archive = try Archive(url: series.appendingPathComponent("Volume 1.cbz"), accessMode: .create)
        for path in ["ComicInfo.xml", "Vol 1/002.png", "Vol 1/001.JPG", "__MACOSX/Vol 1/._000.jpg"] {
            try archive.addEntry(with: path, relativeTo: staging)
        }

        let cover = try #require(SeriesFolder(series).makeCover())
        #expect(cover.lastPathComponent == "cover.jpg")
        #expect(try Data(contentsOf: cover) == firstPage)
    }

    @Test("A series folder with no chapter archives gets no cover")
    func noArchiveNoCover() throws {
        let series = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: series) }
        try FileManager.default.createDirectory(at: series, withIntermediateDirectories: true)
        #expect(SeriesFolder(series).makeCover() == nil)
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
}
