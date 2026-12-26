import Foundation
import HonbakoKit
import ImageIO
import Nuke
import UIKit

@MainActor
final class ReaderPageShapeProbe {
    nonisolated static var isOff: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "HonbakoDebugNoShapeLookahead")
        #else
        false
        #endif
    }

    typealias Result = (_ wide: Bool) -> Void

    private struct Job {
        let id: String
        let run: () async -> Bool?
        let completion: Result
    }

    private var pending: [Job] = []
    private var queued: Set<String> = []
    private var known: [String: Bool] = [:]
    private var renamed: [String: String] = [:]
    private var running = 0
    private let concurrency = 4

    func shape(of id: String) -> Bool? { known[id] }

    func probe(_ page: ChapterPage, id: String, sourceKey: String?, store: ReaderTemporaryPageStore,
               urgent: Bool = false, completion: @escaping Result) {
        guard known[id] == nil, !queued.contains(id) else { return }
        queued.insert(id)
        let job = Job(id: id, run: { await Self.isWide(page, sourceKey: sourceKey, store: store) }, completion: completion)
        if urgent { pending.insert(job, at: 0) } else { pending.append(job) }
        startNext()
    }

    func cancelPending() {
        for job in pending { queued.remove(job.id) }
        pending.removeAll()
    }

    func rename(_ ids: [(old: String, new: String)]) {
        for (old, new) in ids where queued.contains(old) {
            renamed[old] = new
            queued.insert(new)
        }
    }

    private func startNext() {
        while running < concurrency, !pending.isEmpty {
            let job = pending.removeFirst()
            running += 1
            Task { [weak self] in
                let wide = await job.run()
                guard let self else { return }
                running -= 1
                let ids = [job.id] + (renamed.removeValue(forKey: job.id).map { [$0] } ?? [])
                queued.subtract(ids)
                if let wide {
                    for id in ids { known[id] = wide }
                    job.completion(wide)
                }
                startNext()
            }
        }
    }

    nonisolated static func isWide(_ page: ChapterPage, sourceKey: String?, store: ReaderTemporaryPageStore) async -> Bool? {
        let found = await size(of: page, sourceKey: sourceKey, store: store)
        #if DEBUG
        let read = found.size.map { "\(Int($0.width))x\(Int($0.height))" } ?? "unknown"
        await ReaderSpreadDebugLog.note("PROBE read \(page.index + 1) by \(found.how): \(read)")
        #endif
        guard let size = found.size, size.height > 0 else { return nil }
        return shape(ofWidth: size.width, height: size.height,
                     cropsBorders: UserDefaults.standard.bool(forKey: "Reader.cropBorders"))
    }

    nonisolated static func shape(ofWidth width: CGFloat, height: CGFloat, cropsBorders: Bool) -> Bool? {
        guard width > 0, height > 0 else { return nil }
        let aspect = width / height
        if cropsBorders, aspect > 0.8, aspect < 1.25 { return nil }
        return aspect > 1
    }

    nonisolated private static func size(of page: ChapterPage, sourceKey: String?,
                                         store: ReaderTemporaryPageStore) async -> (size: CGSize?, how: String) {
        let url: URL, notes: PageContext?
        switch page.shown {
        case .drawn(let picture): return (picture.size, "memory")
        case .written: return (nil, "none")
        case .packed(let path, let archive):
            guard !page.isWriting else { return (nil, "archive") }
            if let head = await store.firstBytes(archiveHeaderLimit, ofArchiveEntry: path, from: archive),
               let size = pixelSize(of: head, final: false) { return (size, "archive header") }
            guard let file = await store.storeArchiveEntry(from: archive, path: path),
                  let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return (nil, "archive") }
            return (pixelSize(of: source), "archive")
        case .at(let address, let context): (url, notes) = (address, context)
        }
        if url.isFileURL {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return (nil, "file") }
            return (pixelSize(of: source), "file")
        }
        let (address, context) = await HonbakoChapterPageListCache.shared.address(of: url, context: notes)
        var request = URLRequest(url: address)
        if let sourceKey, let source = await SourceList.shared.source(sourceKey) {
            request = await source.imageRequest(for: address, context: context)
        }
        let cache = ImagePipeline.shared.cache
        let cached = ImageRequest(urlRequest: request)
        if cache.containsData(for: cached), let data = cache.cachedData(for: cached) {
            return (pixelSize(of: data), "cache")
        }
        #if HONBAKO_JAVA_EXTENSIONS
        if let picture = JavaExtensionPicture.of(request) {
            guard picture.triesSiteFirst else { return (nil, "reworked") }
            request = JavaExtensionPicture.plain(request)
        }
        #endif
        let header = await headerSize(of: request)
        return (header.size, "header \(header.bytes) B")
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration, delegate: Redirects.Unsigned(), delegateQueue: nil)
    }()

    static let headerLimit = 256 * 1024
    private nonisolated static let archiveHeaderLimit = 64 * 1024

    nonisolated static func headerSize(of request: URLRequest) async -> (size: CGSize?, bytes: Int) {
        var request = request
        request.setValue("bytes=0-\(headerLimit - 1)", forHTTPHeaderField: "Range")
        guard let (bytes, response) = try? await session.bytes(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else { return (nil, 0) }
        var data = Data()
        data.reserveCapacity(16 * 1024)
        var nextCheck = 1024
        do {
            for try await byte in bytes {
                data.append(byte)
                guard data.count >= nextCheck else { continue }
                if let size = pixelSize(of: data, final: false) { bytes.task.cancel(); return (size, data.count) }
                guard data.count < headerLimit else { break }
                nextCheck = data.count * 2
            }
        } catch {
            return (nil, data.count)
        }
        bytes.task.cancel()
        return (pixelSize(of: data, final: false), data.count)
    }

    nonisolated static func pixelSize(of data: Data, final: Bool = true) -> CGSize? {
        if let size = webpSize(of: data) ?? pngSize(of: data) ?? jpegSize(of: data) { return size }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        if final {
            guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
            return pixelSize(of: source)
        }
        let source = CGImageSourceCreateIncremental(options)
        CGImageSourceUpdateData(source, data as CFData, false)
        return pixelSize(of: source)
    }

    nonisolated static func pngSize(of data: Data) -> CGSize? {
        let bytes = [UInt8](data.prefix(24))
        guard bytes.count == 24, bytes[0..<8] == [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
              bytes[12..<16] == [0x49, 0x48, 0x44, 0x52] else { return nil }
        let width = bytes[16..<20].reduce(0) { $0 << 8 | Int($1) }
        let height = bytes[20..<24].reduce(0) { $0 << 8 | Int($1) }
        guard width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    nonisolated static func jpegSize(of data: Data) -> CGSize? {
        let bytes = [UInt8](data)
        guard bytes.count > 4, bytes[0] == 0xff, bytes[1] == 0xd8 else { return nil }
        var turned = false
        var at = 2
        while at + 4 <= bytes.count {
            guard bytes[at] == 0xff else { return nil }
            let marker = bytes[at + 1]
            if marker == 0xff { at += 1; continue }
            if marker == 0x01 || (0xd0...0xd7).contains(marker) { at += 2; continue }
            let length = Int(bytes[at + 2]) << 8 | Int(bytes[at + 3])
            guard length >= 2 else { return nil }
            let body = at + 4
            if marker == 0xe1, body + length - 2 <= bytes.count {
                turned = exifTurnsSideways(bytes[body..<(body + length - 2)]) ?? turned
            }
            if (0xc0...0xcf).contains(marker), ![0xc4, 0xc8, 0xcc].contains(marker) {
                guard body + 5 <= bytes.count else { return nil }
                let height = Int(bytes[body + 1]) << 8 | Int(bytes[body + 2])
                let width = Int(bytes[body + 3]) << 8 | Int(bytes[body + 4])
                guard width > 0, height > 0 else { return nil }
                return turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
            }
            if marker == 0xda { return nil }
            at += 2 + length
        }
        return nil
    }

    nonisolated private static func exifTurnsSideways(_ segment: ArraySlice<UInt8>) -> Bool? {
        let exif = Array(segment)
        guard exif.count > 14, exif[0..<6] == [0x45, 0x78, 0x69, 0x66, 0, 0] else { return nil }
        let tiff = 6
        let little = exif[tiff] == 0x49
        func number(_ at: Int, _ count: Int) -> Int? {
            guard at >= 0, at + count <= exif.count else { return nil }
            let slice = exif[at..<(at + count)]
            return (little ? slice.reversed() : Array(slice)).reduce(0) { $0 << 8 | Int($1) }
        }
        guard let directory = number(tiff + 4, 4), let entries = number(tiff + directory, 2) else { return nil }
        for index in 0..<entries {
            let entry = tiff + directory + 2 + index * 12
            guard let tag = number(entry, 2) else { return nil }
            if tag == 0x0112, let orientation = number(entry + 8, 2) { return (5...8).contains(orientation) }
        }
        return nil
    }

    nonisolated static func webpSize(of data: Data) -> CGSize? {
        let bytes = [UInt8](data.prefix(32))
        guard bytes.count >= 30, bytes[0..<4] == [0x52, 0x49, 0x46, 0x46], bytes[8..<12] == [0x57, 0x45, 0x42, 0x50]
        else { return nil }
        func little(_ at: Int, _ count: Int) -> Int {
            (0..<count).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
        }
        let width: Int, height: Int
        switch String(decoding: bytes[12..<16], as: UTF8.self) {
            case "VP8X":
                width = little(24, 3) + 1
                height = little(27, 3) + 1
            case "VP8L":
                guard bytes[20] == 0x2f else { return nil }
                let bits = little(21, 4)
                width = (bits & 0x3fff) + 1
                height = ((bits >> 14) & 0x3fff) + 1
            case "VP8 ":
                guard bytes[23..<26] == [0x9d, 0x01, 0x2a] else { return nil }
                width = little(26, 2) & 0x3fff
                height = little(28, 2) & 0x3fff
            default:
                return nil
        }
        guard width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    nonisolated private static func pixelSize(of source: CGImageSource) -> CGSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
                as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return (5...8).contains(orientation) ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }
}
