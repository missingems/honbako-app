@testable import Honbako
import HonbakoKit
import Foundation
import Testing
import UIKit

@Suite struct HonbakoSeriesVolumesTests {
    @Test("Local files and personal servers with several volumes open into their volumes")
    func volumeRule() {
        #expect(HonbakoSeriesVolumes.opensVolumes(sourceKey: "local", volumeCount: 2, itemsAreChapters: nil))
        #expect(HonbakoSeriesVolumes.opensVolumes(sourceKey: "komga.home", volumeCount: 5, itemsAreChapters: nil))
        #expect(HonbakoSeriesVolumes.opensVolumes(sourceKey: "kavita.nas", volumeCount: 3, itemsAreChapters: nil))
        #expect(!HonbakoSeriesVolumes.opensVolumes(sourceKey: "local", volumeCount: 1, itemsAreChapters: nil))
        #expect(!HonbakoSeriesVolumes.opensVolumes(sourceKey: "komga.home", volumeCount: 0, itemsAreChapters: nil))
        #expect(!HonbakoSeriesVolumes.opensVolumes(sourceKey: "suwayomi.home", volumeCount: 40, itemsAreChapters: nil))
        #expect(!HonbakoSeriesVolumes.opensVolumes(sourceKey: "honbako.catalog", volumeCount: 120, itemsAreChapters: nil))
        for source in ["local", "komga.home", "kavita.nas"] {
            #expect(!HonbakoSeriesVolumes.opensVolumes(sourceKey: source, volumeCount: 5, itemsAreChapters: true))
            #expect(HonbakoSeriesVolumes.opensVolumes(sourceKey: source, volumeCount: 5, itemsAreChapters: false))
        }
        #expect(HonbakoSeriesVolumes.keepsVolumes(sourceKey: "local"))
        #expect(!HonbakoSeriesVolumes.keepsVolumes(sourceKey: "suwayomi.home"))
    }

    @Test("A Komga server set to use chapters keeps chapters")
    func komgaChapters() throws {
        let suite = "HonbakoSeriesVolumesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(HonbakoSeriesVolumes.keepsVolumes(sourceKey: "komga.home", defaults: defaults))
        defaults.set(true, forKey: "komga.home.useChapters")
        #expect(!HonbakoSeriesVolumes.keepsVolumes(sourceKey: "komga.home", defaults: defaults))
        #expect(HonbakoSeriesVolumes.keepsVolumes(sourceKey: "komga.work", defaults: defaults))
    }

    @Test("Shelf books keep their direct opening unless they are a volume series")
    func shelfBooks() {
        #expect(book(source: "local", key: "drifting", volumes: 6).opensVolumes)
        #expect(!book(source: "local", key: "oneshot", volumes: 1).opensVolumes)
    }

    @Test("A series wears the volume last read; single books and unread series keep their own cover")
    func coverVolume() {
        let read = chapter("vol-2", volume: 2)
        let series = HonbakoBook(manga: HonbakoKit.Manga(sourceKey: FilesSource.key, key: "s", title: "s"),
                                 volumeCount: 3, lastReadChapter: read)
        #expect(series.coverVolume == read)
        #expect(series.seriesCoverBook.coverVolume == nil)
        #expect(series.seriesCoverBook.volumeCount == 3)
        #expect(book(source: FilesSource.key, key: "u", volumes: 3).coverVolume == nil)
        let single = HonbakoBook(manga: HonbakoKit.Manga(sourceKey: FilesSource.key, key: "one", title: "one"),
                                 volumeCount: 1, lastReadChapter: read)
        #expect(single.coverVolume == nil)
        let online = HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "multi.example", key: "m", title: "m"),
                                 volumeCount: 40, lastReadChapter: read)
        #expect(online.coverVolume == nil)
        let chapters = HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "komga.home", key: "c", title: "c"),
                                   volumeCount: 40, itemsAreChapters: true, lastReadChapter: read)
        #expect(chapters.coverVolume == nil, "Chapters have no covers of their own to wear")
    }

    @Test("The book in the reader wears the volume being read, by the shelf's own rule")
    func bookInHand() {
        func worn(_ source: String, _ chapters: [HonbakoKit.Chapter]) -> String? {
            HonbakoBook(manga: HonbakoKit.Manga(sourceKey: source, key: "s", title: "s"), reading: chapters[1], of: chapters).coverVolume?.key
        }
        let volumes = (1...3).map { chapter("v\($0)", volume: Float($0)) }
        #expect(worn(FilesSource.key, volumes) == "v2")
        #expect(worn("komga.home", volumes) == "v2")
        #expect(worn("multi.example", volumes) == nil)
        #expect(worn("komga.home", (1...3).map { chapter("c\($0)", volume: Float($0), title: "Chapter \($0)") }) == nil)
        let single = HonbakoBook(manga: HonbakoKit.Manga(sourceKey: FilesSource.key, key: "s", title: "s"), reading: volumes[0], of: [volumes[0]])
        #expect(single.coverVolume == nil)
    }

    @Test("Volumes read from volume 1, with unnumbered files in imported order at the end")
    func ascendingOrder() {
        let stored = [
            snapshot("extra-b", title: "Bonus B"),
            snapshot("v10", volume: 10),
            snapshot("v2", volume: 2),
            snapshot("extra-a", title: "Bonus A"),
            snapshot("v1c2", volume: 1, chapter: 2),
            snapshot("v1c1", volume: 1, chapter: 1)
        ]
        let keys = HonbakoSeriesVolumes.ascending(stored).map(\.chapter.key)
        #expect(keys == ["v1c1", "v1c2", "v2", "v10", "extra-a", "extra-b"])
        let added = [chapter("c1", chapter: 1), chapter("c3", chapter: 3), chapter("c2", chapter: 2)]
        #expect(HonbakoSeriesVolumes.ascending(added) { $0 }.map(\.key) == ["c1", "c2", "c3"], "Files added in any order")
    }

    @Test("Volume tiles name the volume, then the chapter, then the file")
    func titles() {
        #expect(HonbakoSeriesVolumes.title(for: chapter("a", volume: 3)) == "Vol. 3")
        #expect(HonbakoSeriesVolumes.title(for: chapter("b", chapter: 12.5)) == "Ch. 12.5")
        #expect(HonbakoSeriesVolumes.title(for: chapter("c", volume: 2, chapter: 9)) == "Vol. 2 · Ch. 9")
        #expect(HonbakoSeriesVolumes.title(for: chapter("v", volume: 4, chapter: 4)) == "Vol. 4")
        #expect(HonbakoSeriesVolumes.title(for: chapter("d", title: "Drifting Dragons Extra")) == "Drifting Dragons Extra")
        #expect(HonbakoSeriesVolumes.title(for: chapter("e")) == "Volume")
        #expect(HonbakoSeriesVolumes.numeral(for: chapter("f", volume: 7)) == "7")
        #expect(HonbakoSeriesVolumes.numeral(for: chapter("g", title: "Extra")) == nil)
    }

    @Test("Chapters are called chapters, wherever they are kept")
    func chaptersAndVolumes() {
        func areChapters(_ items: [HonbakoKit.Chapter], _ sourceKey: String) -> Bool {
            HonbakoSeriesVolumes.areChapters(items, sourceKey: sourceKey)
        }
        #expect(areChapters([chapter("a", volume: 1, title: "Chapter 1"), chapter("b", volume: 2, title: "第2話")], "komga.home"))
        #expect(!areChapters([chapter("a", volume: 1, title: "Lanterns v01"), chapter("b", volume: 2, title: "Volume 2")], "komga.home"))
        #expect(!areChapters([chapter("a", volume: 1, title: "Lanterns 01")], "komga.home"), "A bare number says nothing")
        #expect(HonbakoSeriesVolumes.title(for: chapter("a", volume: 12, title: "Chapter 12")) == "Ch. 12")
        #expect(HonbakoSeriesVolumes.title(for: chapter("a", volume: 12, title: "Lanterns v12")) == "Vol. 12")
        #expect(areChapters([chapter("a", chapter: 1), chapter("b", chapter: 2)], "local"))
        #expect(!areChapters([chapter("a", volume: 1, chapter: 1), chapter("b", volume: 5, chapter: 2)], "local"))
        #expect(areChapters([chapter("a", volume: 1, chapter: 3, title: "Blue Harbor v01 c003")], "local"))
        #expect(!areChapters([chapter("a", volume: 1, chapter: 1, title: "Brynhildr - c001-008 (v01)")], "local"))
        #expect(areChapters([chapter("a", volume: 9, title: "Vol.2 Ch.9 - The Box")], "komga.home"))
        #expect(HonbakoSeriesVolumes.title(for: chapter("a", volume: 9, title: "Vol.2 Ch.9 - The Box")) == "Ch. 9")
        #expect(areChapters([chapter("a", volume: 1, chapter: 7), chapter("b", volume: 1, chapter: 8)], "kavita.nas"))
        #expect(!areChapters([chapter("a", volume: 1), chapter("b", volume: 2)], "kavita.nas"))
        #expect(!areChapters([chapter("a", chapter: 1), chapter("b", volume: 1)], "kavita.nas"), "Half and half stays with volumes")
    }

    @Test("A server's book says the same in its list as in the library")
    func sameWords() {
        func manga(_ titles: [String]) -> HonbakoKit.Manga {
            .init(sourceKey: "komga.home", key: "s", title: "s", chapters: titles.enumerated().map {
                chapter("\($0.offset)", volume: Float($0.offset + 1), title: $0.element) })
        }
        let chapters = manga(["Chapter 1", "Chapter 2"]), volumes = manga(["Lanterns v01", "Lanterns v02"])
        #expect(HonbakoBook(manga: chapters).publicationSummary == "2 chapters")
        #expect(HonbakoBook(manga: chapters, volumeCount: 2, itemsAreChapters: true).publicationSummary == "2 chapters")
        #expect(HonbakoBook(manga: volumes).publicationSummary == "2 volumes")
        #expect(HonbakoBook(manga: volumes, volumeCount: 2, itemsAreChapters: false).publicationSummary == "2 volumes")
    }

    @Test("Reading state comes before the file's page count")
    func details() {
        #expect(HonbakoSeriesVolumes.detail(for: snapshot("a", volume: 1), pageCount: 192) == "192 pages")
        #expect(HonbakoSeriesVolumes.detail(for: snapshot("a", volume: 1), pageCount: nil) == nil)
        let reading = snapshot("b", volume: 2, page: 42, total: nil)
        #expect(HonbakoSeriesVolumes.detail(for: reading, pageCount: 200) == "p. 42 of 200")
        #expect(HonbakoSeriesVolumes.progress(for: reading, pageCount: 200) == 0.21)
        #expect(HonbakoSeriesVolumes.detail(for: snapshot("c", volume: 3, page: 5, total: nil), pageCount: nil) == "p. 5")
        let finished = snapshot("d", volume: 4, completed: true, page: 30, total: 30)
        #expect(HonbakoSeriesVolumes.detail(for: finished, pageCount: 30) == "Read")
        #expect(HonbakoSeriesVolumes.progress(for: finished, pageCount: 30) == nil)
    }

    @Test("The volume grid fits two books on a phone, inside page margins")
    func plainLayout() {
        let margins = HonbakoVolumeGridLayout.margin * 2
        let phone = HonbakoVolumeGridLayout(width: 402)
        #expect(phone.columns.count == 2)
        #expect(abs(total(phone) + margins - 402) < 0.01)
        #expect(phone.columns.dropLast().allSatisfy { $0.spacing == HonbakoVolumeGridLayout.gutter })
        #expect(phone.columns.last?.spacing == 0)
        #expect(HonbakoVolumeGridLayout(width: 1180).columns.count == 7)
        #expect(HonbakoVolumeGridLayout(width: 1180, accessibilitySize: true).columns.count == 4)
    }

    @Test("Accessibility text sizes give a phone one wide column for wrapped titles")
    func accessibilityLayout() {
        #expect(HonbakoVolumeGridLayout(width: 402, accessibilitySize: true).columns.count == 1)
        #expect(HonbakoVolumeGridLayout(width: 744, accessibilitySize: true).columns.count == 2)
    }

    @Test("A display with a fold keeps an even column count, folded or flat")
    func foldColumnCount() {
        #expect(HonbakoVolumeGridLayout(width: 1180).columns.count == 7)
        #expect(HonbakoVolumeGridLayout(width: 1180, hasFold: true).columns.count == 8)
        #expect(HonbakoVolumeGridLayout(width: 640, hasFold: true).columns.count == 4)
    }

    @Test("An active fold widens the middle gap so no cover crosses the hinge")
    func foldGap() {
        let fold: ClosedRange<CGFloat> = 560...620
        let layout = HonbakoVolumeGridLayout(width: 1180, hasFold: true, fold: fold)
        #expect(layout.columns.count == 8)
        let margin = HonbakoVolumeGridLayout.margin
        #expect(abs(total(layout) + margin * 2 - 1180) < 0.01)
        var x = margin
        for column in layout.columns {
            let cover = x...(x + column.width)
            #expect(cover.upperBound <= fold.lowerBound - margin + 0.01 || cover.lowerBound >= fold.upperBound + margin - 0.01)
            x += column.width + column.spacing
        }
        #expect(layout.columns[3].spacing == 60 + margin * 2)
    }

    @Test("Half folded, iPhone Duo's covers are one size on both pages, whatever the buttons take from one")
    func foldOneSize() {
        let fold: ClosedRange<CGFloat> = 455.5...495.5
        let layout = HonbakoVolumeGridLayout(width: 867, hasFold: true, fold: fold)
        let flat = HonbakoVolumeGridLayout(width: 867, hasFold: true)
        #expect(layout.isSplit && !flat.isSplit)
        #expect(layout.columns.count == 5 && flat.columns.count == 6)
        #expect(Set(layout.columns.map(\.width)).count == 1)
        #expect(abs(layout.columns[0].width - flat.columns[0].width) < 6)
        let margin = HonbakoVolumeGridLayout.margin
        var x = margin, places: [ClosedRange<CGFloat>] = []
        for column in layout.columns {
            places.append(x...(x + column.width))
            x += column.width + column.spacing
        }
        #expect(places.allSatisfy { $0.upperBound <= fold.lowerBound - margin + 0.01 || $0.lowerBound >= fold.upperBound + margin - 0.01 })
        #expect(abs((places[3].lowerBound - fold.upperBound) - (867 - places[4].upperBound)) < 0.01)
    }

    @Test("Pages of nearly one width keep as many books each; one book a page keeps to the narrower")
    func foldNearlyEven() {
        let layout = HonbakoVolumeGridLayout(width: 1180, hasFold: true, fold: 570...610)
        #expect(layout.columns.count == 8)
        #expect(Set(layout.columns.map(\.width)).count == 1)
        let large = HonbakoVolumeGridLayout(width: 867, accessibilitySize: true, hasFold: true, fold: 455.5...495.5)
        #expect(large.columns.count == 2 && large.columns[0].width == large.columns[1].width)
        #expect(large.columns[1].width <= 867 - 495.5 - HonbakoVolumeGridLayout.margin * 2 + 0.01)
    }

    @Test("A local volume's cover is its first page, with every page counted")
    func localArchiveCover() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = directory.appendingPathComponent("Drifting Dragons v01.cbz")
        try StoredZip.write([
            ("Drifting Dragons v01/003.png", page(.blue)),
            ("Drifting Dragons v01/001.png", page(.red)),
            ("Drifting Dragons v01/002.png", page(.green)),
            ("__MACOSX/.hidden.png", page(.black))
        ], to: archive)

        let artwork = try #require(HonbakoVolumeCoverStore.generate(archive: archive))
        #expect(artwork.pageCount == 3)
        let image = try #require(artwork.image)
        #expect(max(image.size.width, image.size.height) * image.scale <= CGFloat(HonbakoVolumeCoverStore.maximumPixelSize))
        let color = try #require(centerColor(image))
        #expect(color.red > 0.8 && color.green < 0.2 && color.blue < 0.2, "\(color)")

        let cache = directory.appendingPathComponent("Covers", isDirectory: true)
        let store = HonbakoVolumeCoverStore(directory: cache)
        let stored = await store.localArtwork(archive: archive)
        #expect(stored?.pageCount == 3)
        let key = try #require(HonbakoVolumeCoverStore.cacheKey(for: archive))
        #expect(FileManager.default.fileExists(atPath: cache.appendingPathComponent("\(key).jpg").path))
        let reread = await HonbakoVolumeCoverStore(directory: cache).localArtwork(archive: archive)
        #expect(reread?.pageCount == 3)
        #expect(reread?.image != nil)
    }

    @Test("Replacing a volume file gives it a new cover")
    func cacheKeyFollowsTheFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = directory.appendingPathComponent("v02.cbz")
        try StoredZip.write([("001.png", page(.red))], to: archive)
        let first = HonbakoVolumeCoverStore.cacheKey(for: archive)
        try StoredZip.write([("001.png", page(.red)), ("002.png", page(.blue))], to: archive)
        #expect(first != nil)
        #expect(HonbakoVolumeCoverStore.cacheKey(for: archive) != first)
        #expect(HonbakoVolumeCoverStore.cacheKey(for: directory.appendingPathComponent("missing.cbz")) == nil)
    }

    private func book(source: String, key: String, volumes: Int) -> HonbakoBook {
        HonbakoBook(manga: HonbakoKit.Manga(sourceKey: source, key: key, title: key), volumeCount: volumes)
    }

    private func chapter(_ key: String, volume: Float? = nil, chapter: Float? = nil, title: String? = nil) -> HonbakoKit.Chapter {
        HonbakoKit.Chapter(key: key, volumeNumber: volume, chapterNumber: chapter, title: title)
    }

    private func snapshot(_ key: String, volume: Float? = nil, chapter number: Float? = nil, title: String? = nil,
                          completed: Bool = false, page: Int? = nil, total: Int? = nil) -> HonbakoChapterSnapshot {
        HonbakoChapterSnapshot(id: ChapterIdentifier(sourceKey: "local", mangaKey: "series", chapterKey: key),
                            chapter: chapter(key, volume: volume, chapter: number, title: title),
                            completed: completed, currentPage: page, totalPages: total,
                            isCurrent: false, canRead: true)
    }

    private func total(_ layout: HonbakoVolumeGridLayout) -> CGFloat {
        layout.columns.reduce(0) { $0 + $1.width + $1.spacing }
    }

    @MainActor @Test("A fallback volume cover stays with its own series")
    func fallbackCoverKeyedBySeries() throws {
        func print(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30)).image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
            }
        }
        let red = try #require(HonbakoVolumeFallbackCover.image(series: print(.red),
            seriesID: MangaIdentifier(sourceKey: "local", mangaKey: "red"), numeral: "1"))
        let blue = try #require(HonbakoVolumeFallbackCover.image(series: print(.blue),
            seriesID: MangaIdentifier(sourceKey: "local", mangaKey: "blue"), numeral: "1"))
        #expect(red !== blue)
        let middle = try #require(centerColor(blue))
        #expect(middle.blue > 0.8 && middle.red < 0.2, "\(middle)")
    }

    @Test("The printed-cover material keeps an opaque JPEG page's own colours")
    func materialKeepsOpaqueColours() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let olive = UIColor(red: 0.3, green: 0.6, blue: 0.2, alpha: 1)
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600), format: format).jpegData(withCompressionQuality: 0.9) { context in
            olive.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        }
        let original = try #require(UIImage(data: jpeg))
        guard let renderer = HonbakoCoverMetalRenderer.shared else { return }
        let finished = try #require(renderer.render(original))
        let color = try #require(centerColor(finished))
        #expect(abs(color.red - 0.3) < 0.08 && abs(color.green - 0.6) < 0.08 && abs(color.blue - 0.2) < 0.08, "\(color)")
    }

    private func page(_ color: UIColor) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 800, height: 1200), format: format).pngData { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 1200))
        }
    }

    private func centerColor(_ image: UIImage) -> (red: CGFloat, green: CGFloat, blue: CGFloat)? {
        guard let cgImage = image.cgImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(cgImage, in: CGRect(x: -CGFloat(cgImage.width) / 2, y: -CGFloat(cgImage.height) / 2,
                                         width: CGFloat(cgImage.width), height: CGFloat(cgImage.height)))
        return (CGFloat(pixel[0]) / 255, CGFloat(pixel[1]) / 255, CGFloat(pixel[2]) / 255)
    }
}

private enum StoredZip {
    static func write(_ entries: [(path: String, data: Data)], to url: URL) throws {
        var archive = Data()
        var central = Data()
        for entry in entries {
            let name = Data(entry.path.utf8)
            let crc = crc32(entry.data)
            let offset = UInt32(archive.count)
            archive.append(le32(0x04034b50))
            archive.append(le16(20)); archive.append(le16(0)); archive.append(le16(0))
            archive.append(le16(0)); archive.append(le16(0x21))
            archive.append(le32(crc)); archive.append(le32(UInt32(entry.data.count))); archive.append(le32(UInt32(entry.data.count)))
            archive.append(le16(UInt16(name.count))); archive.append(le16(0))
            archive.append(name); archive.append(entry.data)

            central.append(le32(0x02014b50))
            central.append(le16(20)); central.append(le16(20)); central.append(le16(0)); central.append(le16(0))
            central.append(le16(0)); central.append(le16(0x21))
            central.append(le32(crc)); central.append(le32(UInt32(entry.data.count))); central.append(le32(UInt32(entry.data.count)))
            central.append(le16(UInt16(name.count))); central.append(le16(0)); central.append(le16(0))
            central.append(le16(0)); central.append(le16(0)); central.append(le32(0))
            central.append(le32(offset)); central.append(name)
        }
        let centralOffset = UInt32(archive.count)
        archive.append(central)
        archive.append(le32(0x06054b50)); archive.append(le16(0)); archive.append(le16(0))
        archive.append(le16(UInt16(entries.count))); archive.append(le16(UInt16(entries.count)))
        archive.append(le32(UInt32(central.count))); archive.append(le32(centralOffset)); archive.append(le16(0))
        try archive.write(to: url, options: .atomic)
    }

    private static func le16(_ value: UInt16) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private static func le32(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (0xEDB8_8320 & (0 &- (crc & 1))) }
        }
        return ~crc
    }
}
