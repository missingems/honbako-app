import HonbakoKit
import CryptoKit
import Foundation
import ImageIO
import Nuke
import UIKit
import UniformTypeIdentifiers
import ZIPFoundation

struct HonbakoVolumeArtwork: @unchecked Sendable {
    let image: UIImage?
    let pageCount: Int?
}

actor HonbakoVolumeCoverStore {
    static let shared = HonbakoVolumeCoverStore()
    static let maximumPixelSize = 600

    private let directory: URL
    private let memory: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()
    private var running: [String: Task<HonbakoVolumeArtwork?, Never>] = [:]

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HonbakoVolumeCovers", isDirectory: true)) {
        self.directory = directory
    }

    func artwork(for chapter: HonbakoKit.Chapter, manga: HonbakoKit.Manga, source: HonbakoKit.Source? = nil,
                 pipeline: ImagePipeline = .shared) async -> HonbakoVolumeArtwork? {
        if manga.sourceKey == FilesSource.key {
            guard let path = await SavedBooks.ask({ $0.path(of: chapter.key, in: manga.key) })
            else { return nil }
            return await localArtwork(archive: URL.documentsDirectory.appendingPathComponent(path))
        }
        guard let thumbnail = chapter.thumbnail, let url = URL(string: thumbnail) else { return nil }
        return await remoteArtwork(url: url, sourceKey: manga.sourceKey, source: source, pipeline: pipeline)
    }

    func localArtwork(archive: URL) async -> HonbakoVolumeArtwork? {
        guard let key = Self.cacheKey(for: archive) else { return nil }
        if let cached = memory.object(forKey: key as NSString)?.artwork { return cached }
        if let task = running[key] { return await task.value }
        let directory = directory
        let task = Task.detached(priority: .utility) { () -> HonbakoVolumeArtwork? in
            if let stored = Self.readCache(key: key, in: directory) { return stored }
            guard let generated = Self.generate(archive: archive) else { return nil }
            Self.writeCache(generated, key: key, in: directory)
            return generated
        }
        running[key] = task
        let artwork = await task.value
        running[key] = nil
        if let artwork { remember(artwork, key: key) }
        return artwork
    }

    nonisolated func displayCover(of chapter: HonbakoKit.Chapter, in manga: HonbakoKit.Manga, maximumPixelSize: Int) async -> UIImage? {
        guard let path = await SavedBooks.ask({ $0.path(of: chapter.key, in: manga.key) }) else { return nil }
        let archive = URL.documentsDirectory.appendingPathComponent(path)
        return await Task.detached(priority: .userInitiated) {
            Self.firstPicture(of: archive, pages: BookFile.pages(of: archive), maximumPixelSize: maximumPixelSize)
        }.value
    }

    private func remoteArtwork(url: URL, sourceKey: String, source: HonbakoKit.Source?,
                               pipeline: ImagePipeline) async -> HonbakoVolumeArtwork? {
        let key = "remote:\(sourceKey):\(url.absoluteString)"
        if let cached = memory.object(forKey: key as NSString)?.artwork { return cached }
        let source = if let source { source } else { await SourceList.shared.source(sourceKey) }
        let request = if let source { await source.imageRequest(for: url, context: nil) } else { URLRequest(url: url) }
        var artworkRequest = ImageRequest(urlRequest: HonbakoCoverArtworkLoader.told(request, apartFor: sourceKey),
                                          processors: [HonbakoCoverMaterialProcessor(scope: key.hashValue)])
        artworkRequest.thumbnail = .init(size: CGSize(width: Self.maximumPixelSize, height: 1), unit: .pixels, contentMode: .aspectFill)
        artworkRequest.imageID = HonbakoCoverArtworkLoader.diskIdentity(sourceKey: sourceKey, version: source?.version ?? 0,
                                                                        url: request.url ?? url)
        guard let image = try? await pipeline.image(for: artworkRequest) else { return nil }
        let artwork = HonbakoVolumeArtwork(image: image, pageCount: nil)
        remember(artwork, key: key)
        return artwork
    }

    private final class Entry {
        let artwork: HonbakoVolumeArtwork
        init(_ artwork: HonbakoVolumeArtwork) { self.artwork = artwork }
    }

    private func remember(_ artwork: HonbakoVolumeArtwork, key: String) {
        let pixels = artwork.image?.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        memory.setObject(Entry(artwork), forKey: key as NSString, cost: max(1, pixels))
    }

    nonisolated private static let materialVersion = "material-v3"

    nonisolated static func cacheKey(for archive: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: archive.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value else { return nil }
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let identity = "\(archive.standardizedFileURL.path)|\(size)|\(modified)|\(materialVersion)"
        return SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func generate(archive url: URL) -> HonbakoVolumeArtwork? {
        let pages = BookFile.pages(of: url)
        guard !pages.isEmpty else { return nil }
        let image = firstPicture(of: url, pages: pages).map { HonbakoCoverMetalRenderer.shared?.render($0) ?? $0 }
        let imagePages = pages.filter { if case .written = $0.leaf { false } else { true } }.count
        return HonbakoVolumeArtwork(image: image, pageCount: imagePages > 0 ? imagePages : nil)
    }

    nonisolated private static func firstPicture(of url: URL, pages: [HonbakoKit.Page], maximumPixelSize: Int = maximumPixelSize) -> UIImage? {
        let firstImage = pages.lazy.compactMap { page -> String? in
            guard case let .packed(path, _) = page.leaf,
                  BookFile.pictureKinds.contains((path as NSString).pathExtension.lowercased())
            else { return nil }
            return path
        }.first ?? (LocalEPUB.isEPUB(url) ? LocalEPUB.coverPath(of: url) : nil)
        guard let firstImage, let archive = openArchive(url), let entry = archive[firstImage] else { return nil }
        var data = Data()
        guard (try? archive.extract(entry, consumer: { data.append($0) })) != nil else { return nil }
        return downsample(data, maximumPixelSize: maximumPixelSize)
    }

    nonisolated private static func openArchive(_ url: URL) -> Archive? {
        do { return try Archive(url: url, accessMode: .read) } catch { return nil }
    }

    nonisolated static func downsample(_ data: Data, maximumPixelSize: Int = maximumPixelSize) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }

    private struct Metadata: Codable {
        let pageCount: Int
        let hasImage: Bool
    }

    nonisolated private static func readCache(key: String, in directory: URL) -> HonbakoVolumeArtwork? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("\(key).json")),
              let metadata = try? JSONDecoder().decode(Metadata.self, from: data) else { return nil }
        let image = metadata.hasImage
            ? (try? Data(contentsOf: directory.appendingPathComponent("\(key).jpg"))).flatMap { downsample($0) }
            : nil
        if metadata.hasImage, image == nil { return nil }
        return HonbakoVolumeArtwork(image: image, pageCount: metadata.pageCount)
    }

    nonisolated private static func writeCache(_ artwork: HonbakoVolumeArtwork, key: String, in directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let jpeg = artwork.image?.jpegData(compressionQuality: 0.85)
        if let jpeg { try? jpeg.write(to: directory.appendingPathComponent("\(key).jpg"), options: .atomic) }
        let metadata = Metadata(pageCount: artwork.pageCount ?? 0, hasImage: jpeg != nil)
        if let data = try? JSONEncoder().encode(metadata) {
            try? data.write(to: directory.appendingPathComponent("\(key).json"), options: .atomic)
        }
    }
}
