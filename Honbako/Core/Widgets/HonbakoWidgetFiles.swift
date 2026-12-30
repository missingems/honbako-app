import CryptoKit
import Foundation
import UIKit

enum HonbakoWidgetFiles {
    static let coverSize = CGSize(width: 480, height: 720)

    struct Cover: Sendable {
        let bookID: String
        let name: String
        let standIn: String?
        var names: [String] { [name] + (standIn.map { [$0] } ?? []) }

        init?(_ book: HonbakoBook) {
            guard let cover = book.coverURL else { return nil }
            bookID = Self.id(of: book)
            let series = bookID + "\u{0}" + cover.absoluteString, size = "\u{0}\(Int(coverSize.width))x\(Int(coverSize.height))"
            name = Self.file(series + (book.coverVolume.map { "\u{0}own\u{0}" + $0.key } ?? "") + size)
            standIn = book.coverVolume == nil ? nil : Self.file(series + size)
        }

        static func id(of book: HonbakoBook) -> String { book.id.sourceKey + "\u{0}" + book.id.mangaKey }

        private static func file(_ identity: String) -> String {
            SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined() + ".jpg"
        }
    }

    struct Written: Sendable {
        let snapshot: HonbakoWidgetSnapshot
        let changedKinds: Set<String>
        let accessChanged: Bool
        let coversChanged: Bool
    }

    private static func coverFolder(in directory: URL) -> URL {
        directory.appendingPathComponent("covers", isDirectory: true)
    }

    static func missing(_ covers: [Cover], in directory: URL) -> Set<String> {
        let folder = coverFolder(in: directory)
        return Set(covers.map(\.name).filter { !FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) })
    }

    static func write(_ captured: HonbakoWidgetSnapshot, covers: [Cover], images: [String: UIImage],
                      bindings: [String: HonbakoWidgetSnapshot.Binding] = [:], replacing previous: HonbakoWidgetSnapshot?, in directory: URL) throws -> Written {
        let files = FileManager.default
        let old = previous ?? HonbakoWidgetSnapshot.read(from: directory)
        let folder = coverFolder(in: directory)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let oldBooks = [old.resume].compactMap { $0 } + old.updates + (old.shelf ?? [])
        var coverFiles: [String: String] = [:]
        for cover in covers {
            let file = try cover.names.first { name in
                let destination = folder.appendingPathComponent(name)
                if !files.fileExists(atPath: destination.path), let image = images[name], let data = jpeg(of: image) {
                    try data.write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                }
                return files.fileExists(atPath: destination.path)
            }
            if let file {
                coverFiles[cover.bookID] = file
            } else {
                let oldFile = oldBooks.first { $0.id == cover.bookID }?.coverFile
                if let oldFile, let url = HonbakoWidgetSnapshot.coverURL(file: oldFile, directory: directory),
                   files.fileExists(atPath: url.path) { coverFiles[cover.bookID] = oldFile }
            }
        }
        func binding(of id: String) -> HonbakoWidgetSnapshot.Binding? {
            guard var binding = bindings[id] else { return nil }
            if isDrawn(binding, in: directory) { return binding }
            if let oldBinding = oldBooks.first(where: { $0.id == id })?.binding, isDrawn(oldBinding, in: directory) { return oldBinding }
            binding.body = nil
            return binding
        }
        var snapshot = captured
        if var resume = snapshot.resume {
            resume.coverFile = coverFiles[resume.id]
            resume.binding = binding(of: resume.id)
            snapshot.resume = resume
        }
        snapshot.updates = snapshot.updates.map { book in
            var book = book
            book.coverFile = coverFiles[book.id]
            book.binding = binding(of: book.id)
            return book
        }
        snapshot.shelf = snapshot.shelf?.map { book in
            var book = book
            book.coverFile = coverFiles[book.id]
            book.binding = binding(of: book.id)
            return book
        }
        snapshot = snapshot.removingLockedData(at: .now)
        var comparable = snapshot
        comparable.generatedAt = old.generatedAt
        let accessChanged = old.proExpiresAt != snapshot.proExpiresAt
        var changedKinds: Set<String> = []
        if old.resume != snapshot.resume { changedKinds.insert(HonbakoWidgetSnapshot.resumeKind) }
        if accessChanged || old.readingDays != snapshot.readingDays { changedKinds.insert(HonbakoWidgetSnapshot.timeKind) }
        if accessChanged || old.updates != snapshot.updates || old.libraryCheckedAt != snapshot.libraryCheckedAt {
            changedKinds.insert(HonbakoWidgetSnapshot.updatesKind)
        }
        if old.shelf != snapshot.shelf { changedKinds.insert(HonbakoWidgetSnapshot.shelfKind) }
        if comparable != old {
            try JSONEncoder().encode(snapshot).write(to: directory.appendingPathComponent(HonbakoWidgetSnapshot.fileName),
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        let retained = Set(([snapshot.resume?.coverFile] + (snapshot.updates + (snapshot.shelf ?? [])).map(\.coverFile)).compactMap { $0 })
        for file in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            where !retained.contains(file.lastPathComponent) {
            try? files.removeItem(at: file)
        }
        let bodies = Set((([snapshot.resume].compactMap { $0 } + snapshot.updates + (snapshot.shelf ?? [])).map(\.binding) + [.ordinary])
            .compactMap { $0?.body }.flatMap { body in [false, true].map { HonbakoWidgetSnapshot.Binding.file(body, dark: $0) } })
        for file in (try? files.contentsOfDirectory(at: directory.appendingPathComponent("bindings", isDirectory: true), includingPropertiesForKeys: nil)) ?? []
            where !bodies.contains(file.lastPathComponent) {
            try? files.removeItem(at: file)
        }
        let oldCovers = Dictionary(old.updates.map { ($0.id, $0.coverFile) }, uniquingKeysWith: { first, _ in first })
        let coversChanged = snapshot.updates.contains { book in oldCovers[book.id].map { $0 != book.coverFile } ?? false }
        return Written(snapshot: comparable != old ? snapshot : old, changedKinds: changedKinds, accessChanged: accessChanged,
                       coversChanged: coversChanged)
    }

    private static func isDrawn(_ binding: HonbakoWidgetSnapshot.Binding, in directory: URL) -> Bool {
        guard let body = binding.body else { return false }
        return [false, true].allSatisfy { dark in
            HonbakoWidgetSnapshot.bodyURL(file: HonbakoWidgetSnapshot.Binding.file(body, dark: dark), directory: directory)
                .map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        }
    }

    static func jpeg(of image: UIImage) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let scaled = UIGraphicsImageRenderer(size: coverSize, format: format).image { _ in
            let scale = max(coverSize.width / max(1, image.size.width), coverSize.height / max(1, image.size.height))
            let target = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(x: (coverSize.width - target.width) / 2, y: (coverSize.height - target.height) / 2,
                                  width: target.width, height: target.height))
        }
        return scaled.jpegData(compressionQuality: 0.85)
    }
}
