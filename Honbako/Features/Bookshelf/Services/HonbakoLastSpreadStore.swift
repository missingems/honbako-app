import CryptoKit
import HonbakoKit
import ImageIO
import UIKit
import UniformTypeIdentifiers

final class HonbakoLastSpreadStore: @unchecked Sendable {
    struct Facts: Codable, Equatable, Sendable {
        var paired: Bool
        var rightToLeft: Bool
        var readingFraction: Double
        var pageCount: Int?
        var viewportWidth: Int
        var viewportHeight: Int
        var paper: String
        var earlierPages: Int?
        var pageOffset: Bool?
        var chapterKey: String?
        var page: Int?
        var finished: Bool?
        var textLayout: String?

        func fits(paired: Bool, rightToLeft: Bool, viewport: CGSize, paper: UIColor, pageOffset: Bool? = nil,
                  textLayout: String? = nil) -> Bool {
            self.paired == paired && self.rightToLeft == rightToLeft && viewportWidth == Int(viewport.width.rounded())
                && viewportHeight == Int(viewport.height.rounded()) && HonbakoLastSpreadStore.isPaper(self.paper, paper)
                && (!paired || pageOffset == nil || self.pageOffset == nil || self.pageOffset == pageOffset)
                && (self.textLayout == nil || self.textLayout == textLayout)
        }

        func shows(chapterKey: String?, page: Int?) -> Bool {
            guard let chapterKey, let kept = self.chapterKey, kept == chapterKey, finished != true else { return false }
            guard let page, let keptPage = self.page else { return true }
            return page == keptPage
        }

        func sharesPages(with other: Facts) -> Bool {
            var other = other
            other.earlierPages = earlierPages
            other.finished = finished
            return self == other
        }
    }

    static func textLayout(isText: Bool) -> String? {
        isText ? UserDefaults.standard.string(forKey: "Reader.textReaderStyle") ?? "paged" : nil
    }

    struct EarlierPages: Sendable {
        var facts: Facts
        var pages: [UIImage]
    }

    struct Place: Equatable, Sendable {
        var chapterKey: String
        var page: Int
        var finished: Bool = false
    }

    static func expectedPlace(chapterKey: String?, bookmark: HonbakoBookmarkSnapshot?) -> (chapterKey: String, page: Int?)? {
        if let chapterKey { return (chapterKey, bookmark?.chapterKey == chapterKey ? bookmark?.page : nil) }
        return bookmark.map { ($0.chapterKey, $0.page) }
    }

    static let shared = HonbakoLastSpreadStore()
    static let maximumPixelSize: CGFloat = 2880
    static let limit = 120
    private static let kind = "heic"

    private let directory: URL
    private let queue = DispatchQueue(label: "Honbako.LastSpreads", qos: .utility)
    private static let reading = DispatchQueue.global(qos: .userInitiated)

    private let lock = NSLock()
    private var pageCounts: [String: Int?] = [:]
    private var keptPageCounts: [String: Int]?

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HonbakoLastSpreads.2", isDirectory: true)) {
        self.directory = directory
        queue.async { [older = directory.deletingLastPathComponent().appendingPathComponent("HonbakoLastSpreads", isDirectory: true)] in
            try? FileManager.default.removeItem(at: older)
        }
        queue.async { [self] in readPageCounts() }
    }

    static func key(for manga: HonbakoKit.Manga) -> String { manga.sourceKey + "|" + manga.key }

    static func name(of paper: UIColor) -> String {
        let parts = parts(of: paper)
        return String(format: "%02x%02x%02x", Int((parts[0] * 255).rounded()), Int((parts[1] * 255).rounded()),
                      Int((parts[2] * 255).rounded()))
    }

    private static func parts(of paper: UIColor) -> [CGFloat] {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let color = paper.cgColor.converted(to: space, intent: .defaultIntent, options: nil),
              let parts = color.components, parts.count >= 3 else { return [1, 1, 1] }
        return parts.prefix(3).map { min(1, max(0, $0)) }
    }

    fileprivate static func isPaper(_ name: String, _ paper: UIColor) -> Bool {
        guard name.count == 6, let value = Int(name, radix: 16) else { return false }
        let kept = [CGFloat((value >> 16) & 0xff) / 255, CGFloat((value >> 8) & 0xff) / 255, CGFloat(value & 0xff) / 255]
        return zip(kept, parts(of: paper)).allSatisfy { abs($0 - $1) < 0.04 }
    }

    private static func fileName(for key: String) -> String {
        let digits = Array("0123456789abcdef".utf8)
        let bytes = SHA256.hash(data: Data(key.utf8)).prefix(16).flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func base(for key: String) -> URL { directory.appendingPathComponent(Self.fileName(for: key)) }

    func pageCount(for key: String) -> Int? {
        lock.lock()
        let known = pageCounts[key], kept = keptPageCounts
        lock.unlock()
        if let known { return known }
        let count = kept.map { $0[Self.fileName(for: key)] } ?? facts(for: key)?.pageCount
        lock.withLock {
            if pageCounts.count >= 4096 { pageCounts.removeAll() }
            if pageCounts[key] == nil { pageCounts[key] = .some(count) }
        }
        return count
    }

    private func readPageCounts() {
        struct Count: Decodable { var pageCount: Int? }
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var counts: [String: Int] = [:]
        for file in files where file.pathExtension == Self.kind {
            guard let data = try? Data(contentsOf: file.deletingPathExtension().appendingPathExtension("json")) else { continue }
            counts[file.deletingPathExtension().lastPathComponent] = (try? JSONDecoder().decode(Count.self, from: data))?.pageCount
        }
        lock.withLock { keptPageCounts = counts }
    }

    private func remember(_ count: Int?, for key: String) {
        lock.withLock {
            pageCounts[key] = .some(count)
            keptPageCounts?[Self.fileName(for: key)] = count
        }
    }

    func facts(for key: String) -> Facts? {
        let base = base(for: key)
        guard FileManager.default.fileExists(atPath: base.appendingPathExtension(Self.kind).path),
              let data = try? Data(contentsOf: base.appendingPathExtension("json")) else { return nil }
        return try? JSONDecoder().decode(Facts.self, from: data)
    }

    func print(for key: String) async -> UIImage? {
        let url = base(for: key).appendingPathExtension(Self.kind)
        return await withCheckedContinuation { continuation in
            Self.reading.async {
                let options = [kCGImageSourceShouldCache: false] as CFDictionary
                let decode = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, decode) else {
                    return continuation.resume(returning: nil)
                }
                let ready = HonbakoScreenPrint.copy(of: image) ?? image
                _ = HonbakoScreenPrint.flight(of: ready)
                continuation.resume(returning: UIImage(cgImage: ready))
            }
        }
    }

    func earlierPages(for key: String, count: Int) async -> [UIImage] {
        guard count > 0 else { return [] }
        let base = base(for: key)
        return await withCheckedContinuation { continuation in
            Self.reading.async {
                let options = [kCGImageSourceShouldCache: false] as CFDictionary
                let decode = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                let read = HonbakoBookRiffleStageView.concurrently(count: count) { index -> UIImage? in
                    guard let source = CGImageSourceCreateWithURL(Self.earlierPage(index, of: base) as CFURL, options)
                    else { return nil }
                    return CGImageSourceCreateImageAtIndex(source, 0, decode).map { UIImage(cgImage: $0) }
                }
                let pages = read.prefix { $0 != nil }.compactMap { $0 }
                continuation.resume(returning: pages)
            }
        }
    }

    func earlierPages(for key: String) async -> EarlierPages? {
        guard let facts = facts(for: key), let count = facts.earlierPages, count > 0 else { return nil }
        let pages = await earlierPages(for: key, count: count)
        return self.facts(for: key) == facts ? .init(facts: facts, pages: pages) : nil
    }

    private static func earlierPage(_ index: Int, of base: URL) -> URL {
        base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + "-p\(index).jpg")
    }

    static let earlierPageLimit = 20
    static let earlierPagePixelSize: CGFloat = 900
    static let distantPagePixelSize: CGFloat = 640
    static func pixelSize(ofEarlierPage index: Int) -> CGFloat { index < 4 ? earlierPagePixelSize : distantPagePixelSize }

    func keep(_ image: UIImage, earlierPages: [UIImage] = [], facts: Facts, for key: String) {
        guard let source = image.cgImage else { return }
        let earlier = earlierPages.prefix(Self.earlierPageLimit).compactMap(\.cgImage)
        var facts = facts
        facts.earlierPages = earlier.count
        let facts0 = facts
        let base = base(for: key), directory = directory
        remember(facts.pageCount, for: key)
        queue.async { [self] in
            let previous = (try? Data(contentsOf: base.appendingPathExtension("json")))
                .flatMap { try? JSONDecoder().decode(Facts.self, from: $0) }
            var facts = facts0
            let keepsEarlier = previous.map {
                earlier.count < max(1, $0.earlierPages ?? 0) && $0.readingFraction == facts.readingFraction && $0.pageCount == facts.pageCount && $0.paired == facts.paired
                    && $0.rightToLeft == facts.rightToLeft && $0.chapterKey == facts.chapterKey && $0.page == facts.page
            } == true
            if keepsEarlier { facts.earlierPages = previous?.earlierPages ?? 0 }
            let paper = Self.color(named: facts.paper)
            guard let data = Self.data(of: source, on: paper),
                  let json = try? JSONEncoder().encode(facts) else { return }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let previous, !previous.sharesPages(with: facts) {
                var unplaced = facts
                unplaced.chapterKey = nil
                unplaced.earlierPages = 0
                try? JSONEncoder().encode(unplaced).write(to: base.appendingPathExtension("json"), options: .atomic)
            }
            try? data.write(to: base.appendingPathExtension(Self.kind), options: .atomic)
            if !keepsEarlier { Self.removeEarlierPages(of: base) }
            for (index, page) in earlier.enumerated() {
                guard let data = Self.small(page, longest: Self.pixelSize(ofEarlierPage: index), on: paper).jpegData(compressionQuality: 0.8) else { break }
                try? data.write(to: Self.earlierPage(index, of: base), options: .atomic)
            }
            try? json.write(to: base.appendingPathExtension("json"), options: .atomic)
            let trimmed = Self.trim(directory), kept = facts.pageCount
            lock.withLock {
                keptPageCounts?[base.lastPathComponent] = kept
                guard !trimmed.isEmpty else { return }
                trimmed.forEach { keptPageCounts?[$0] = nil }
                pageCounts.removeAll()
            }
        }
    }

    private static func color(named name: String) -> UIColor {
        guard name.count == 6, let value = Int(name, radix: 16) else { return .white }
        return UIColor(red: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255,
                       blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }

    private static func data(of print: CGImage, on paper: UIColor) -> Data? {
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(print.alphaInfo)
        let whole = opaque && CGFloat(max(print.width, print.height)) <= maximumPixelSize
        guard let image = whole ? print : small(print, longest: maximumPixelSize, on: paper).cgImage else { return nil }
        let data = NSMutableData()
        for type in [UTType.heic, .jpeg] {
            data.length = 0
            guard let writer = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
            if CGImageDestinationFinalize(writer) { return data as Data }
        }
        return nil
    }

    private static func small(_ source: CGImage, longest limit: CGFloat, on paper: UIColor) -> UIImage {
        let longest = CGFloat(max(source.width, source.height))
        let scale = min(1, limit / max(1, longest))
        let size = CGSize(width: (CGFloat(source.width) * scale).rounded(), height: (CGFloat(source.height) * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            paper.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.cgContext.interpolationQuality = .high
            UIImage(cgImage: source).draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static func removeEarlierPages(of base: URL) {
        for index in 0..<Self.earlierPageLimit {
            try? FileManager.default.removeItem(at: earlierPage(index, of: base))
        }
    }

    func forget(_ key: String) {
        let base = base(for: key)
        remember(nil, for: key)
        queue.async {
            try? FileManager.default.removeItem(at: base.appendingPathExtension(Self.kind))
            try? FileManager.default.removeItem(at: base.appendingPathExtension("json"))
            Self.removeEarlierPages(of: base)
        }
    }

    func flush() async {
        await withCheckedContinuation { continuation in queue.async { continuation.resume() } }
    }

    private static func trim(_ directory: URL) -> [String] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
            .filter({ $0.pathExtension == kind }), files.count > limit else { return [] }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 < $1.1 }
        let old = dated.prefix(files.count - limit).map(\.0)
        for file in old {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: file.deletingPathExtension().appendingPathExtension("json"))
            removeEarlierPages(of: file.deletingPathExtension())
        }
        return old.map { $0.deletingPathExtension().lastPathComponent }
    }
}
