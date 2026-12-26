@testable import Honbako
import Foundation
import HonbakoKit
import Testing
import UIKit

struct HonbakoWidgetFilesTests {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("widget-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func book(_ key: String, volume: String? = nil) -> HonbakoBook {
        HonbakoBook(manga: .init(sourceKey: FilesSource.key, key: key, title: key, cover: "https://example.com/\(key).jpg"),
                    volumeCount: volume == nil ? 0 : 3, lastReadChapter: volume.map { .init(key: $0) })
    }

    private func snapshot(resume: String, page: Int = 1) -> HonbakoWidgetSnapshot {
        .init(generatedAt: .now, resume: .init(sourceID: FilesSource.key, mangaID: resume, title: resume, page: page),
              updates: [], readingDays: [])
    }

    private var picture: UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 100, height: 150)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 150))
        }
    }

    @Test("A cover is drawn once at the widgets' size, named by the book, and cleared away when no widget shows it")
    func covers() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try #require(HonbakoWidgetFiles.Cover(book("one"))), second = try #require(HonbakoWidgetFiles.Cover(book("two")))
        #expect(HonbakoWidgetFiles.missing([first, second], in: directory) == [first.name, second.name])

        var written = try HonbakoWidgetFiles.write(snapshot(resume: "one"), covers: [first], images: [first.name: picture],
                                                   replacing: nil, in: directory)
        #expect(written.snapshot.resume?.coverFile == first.name)
        #expect(written.changedKinds.contains(HonbakoWidgetSnapshot.resumeKind))
        #expect(HonbakoWidgetSnapshot.read(from: directory) == written.snapshot)
        #expect(HonbakoWidgetFiles.missing([first, second], in: directory) == [second.name])
        let file = try #require(HonbakoWidgetSnapshot.coverURL(file: first.name, directory: directory))
        #expect(UIImage(contentsOfFile: file.path)?.cgImage?.width == Int(HonbakoWidgetFiles.coverSize.width))

        written = try HonbakoWidgetFiles.write(snapshot(resume: "two"), covers: [second], images: [second.name: picture],
                                               replacing: written.snapshot, in: directory)
        #expect(written.snapshot.resume?.coverFile == second.name)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("A cover not in memory yet leaves the book the one it had")
    func keepsTheOldCover() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let series = try #require(HonbakoWidgetFiles.Cover(book("one", volume: "v1")))
        let next = try #require(HonbakoWidgetFiles.Cover(book("one", volume: "v2")))
        #expect(series.name != next.name, "A series wears the volume last read")
        let written = try HonbakoWidgetFiles.write(snapshot(resume: "one"), covers: [series], images: [series.name: picture],
                                                   replacing: nil, in: directory)
        let later = try HonbakoWidgetFiles.write(snapshot(resume: "one", page: 2), covers: [next], images: [:],
                                                 replacing: written.snapshot, in: directory)
        #expect(later.snapshot.resume?.coverFile == series.name)
        #expect(later.snapshot.resume?.page == 2)
        #expect(later.changedKinds == [HonbakoWidgetSnapshot.resumeKind])
    }

    @Test("Writing the same content again changes nothing")
    func unchanged() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let written = try HonbakoWidgetFiles.write(snapshot(resume: "one"), covers: [], images: [:], replacing: nil, in: directory)
        let file = directory.appendingPathComponent(HonbakoWidgetSnapshot.fileName)
        let before = try Data(contentsOf: file)
        let again = try HonbakoWidgetFiles.write(snapshot(resume: "one"), covers: [], images: [:], replacing: nil, in: directory)
        #expect(again.changedKinds.isEmpty)
        #expect(!again.accessChanged)
        #expect(again.snapshot == written.snapshot)
        #expect(try Data(contentsOf: file) == before)
    }
}
