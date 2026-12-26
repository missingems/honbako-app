import Foundation
import HonbakoKit
import ZIPFoundation
import UIKit

actor ReaderTemporaryPageStore {
    private static var sessionsDirectory: URL {
        URL.cachesDirectory.appendingPathComponent("ReaderSessions", isDirectory: true)
    }
    private static let leftoverPrefix = "ReaderSessions-old-"

    private struct ArchiveEntry: Hashable {
        let archive: URL
        let path: String
    }

    private final class OpenArchive {
        let url: URL
        let version: Version?
        let archive: Archive
        private var entries: [String: Entry] = [:]
        private var unread: AnyIterator<Entry>

        init(url: URL, version: Version?) throws {
            self.url = url
            self.version = version
            archive = try Archive(url: url, accessMode: .read) as Archive
            unread = archive.makeIterator()
        }

        func entry(_ path: String) -> Entry? {
            if let known = entries[path] { return known }
            while let entry = unread.next() {
                let name = entry.path
                if entries[name] == nil { entries[name] = entry }
                if name == path { return entry }
            }
            return nil
        }
    }

    private struct Version: Equatable {
        let file: UInt64?
        let size: UInt64?
        let modified: Date?

        init?(of url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
            file = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
            size = (attributes[.size] as? NSNumber)?.uint64Value
            modified = attributes[.modificationDate] as? Date
        }
    }

    private let directory: URL
    private var extracted: [ArchiveEntry: URL] = [:]
    private var archives: [OpenArchive] = []
    private static let openArchiveLimit = 3

    init() {
        directory = Self.sessionsDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func store(_ image: UIImage, chapterKey: String, pageIndex: Int) -> URL? {
        guard let data = image.pngData() else { return nil }
        let url = directory.appendingPathComponent("\(chapterKey.hashValue)-\(pageIndex).png")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            AppLog.problem("ReaderTemporaryPageStore: writing page \(pageIndex) failed: \(error)")
            return nil
        }
    }

    func storeArchiveEntry(from archiveURL: URL, path: String) -> URL? {
        guard !Task.isCancelled else { return nil }
        let key = ArchiveEntry(archive: archiveURL, path: path)
        if let url = extracted[key], FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        guard let archive = openArchive(at: archiveURL) else { return nil }
        guard let entry = archive.entry(path) else {
            AppLog.problem("ReaderTemporaryPageStore: \(archiveURL.lastPathComponent) has no entry \(path)")
            return nil
        }
        guard entry.uncompressedSize <= 250 * 1024 * 1024 else {
            AppLog.problem("ReaderTemporaryPageStore: entry \(path) is too large (\(entry.uncompressedSize) bytes)")
            return nil
        }

        var url = directory.appendingPathComponent(UUID().uuidString)
        let pathExtension = (path as NSString).pathExtension
        if !pathExtension.isEmpty {
            url.appendPathExtension(pathExtension)
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            _ = try archive.archive.extract(entry, to: url, skipCRC32: true)
        } catch {
            try? FileManager.default.removeItem(at: url)
            AppLog.problem("ReaderTemporaryPageStore: extracting \(path) failed: \(error)")
            return nil
        }
        extracted[key] = url
        return url
    }

    func firstBytes(_ count: Int, ofArchiveEntry path: String, from archiveURL: URL) -> Data? {
        guard !Task.isCancelled, count > 0, let archive = openArchive(at: archiveURL), let entry = archive.entry(path) else { return nil }
        var data = Data()
        do {
            _ = try archive.archive.extract(entry, bufferSize: count, skipCRC32: true) { chunk in
                data.append(chunk)
                if data.count >= count { throw CancellationError() }
            }
        } catch is CancellationError {
        } catch { return nil }
        return data
    }

    private func openArchive(at url: URL) -> OpenArchive? {
        let version = Version(of: url)
        if let index = archives.firstIndex(where: { $0.url == url }) {
            let kept = archives.remove(at: index)
            if kept.version == version {
                archives.append(kept)
                return kept
            }
        }
        do {
            let archive = try OpenArchive(url: url, version: version)
            archives.append(archive)
            if archives.count > Self.openArchiveLimit { archives.removeFirst() }
            return archive
        } catch {
            AppLog.problem("ReaderTemporaryPageStore: opening \(url.lastPathComponent) failed: \(error)")
            return nil
        }
    }

    func removeAll() {
        extracted.removeAll()
        archives.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    static func removeAllSessions() {
        let caches = URL.cachesDirectory
        try? FileManager.default.moveItem(at: sessionsDirectory, to: caches.appendingPathComponent(leftoverPrefix + UUID().uuidString))
        Task.detached(priority: .utility) {
            for folder in caches.files where folder.lastPathComponent.hasPrefix(leftoverPrefix) {
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }
}
