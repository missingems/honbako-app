import Foundation
import HonbakoKit
import UIKit
import ZIPFoundation

struct BookFile {
    enum Kind: String, CaseIterable, Sendable {
        case cbz, zip, epub

        var name: String { NSLocalizedString("import.kind.\(rawValue)") }
    }

    enum Problem: Error { case wrongKind, unreadable, empty, notCopied }

    static let pictureKinds: Set<String> = ["jpg", "jpeg", "jfif", "png", "webp", "gif", "heic", "avif", "bmp", "tif", "tiff"]
    static let textKinds: Set<String> = ["txt", "md"]

    static func kind(of name: String) -> String { (name as NSString).pathExtension.lowercased() }
    static func isPicture(_ name: String) -> Bool { pictureKinds.contains(kind(of: name)) }

    let url: URL, kind: Kind
    private let zip: Archive
    private let content: Content

    private enum Content { case pages([ZIPFoundation.Entry]), book(LocalEPUB) }

    init(_ url: URL) throws(Problem) {
        guard let kind = Kind(rawValue: url.pathExtension.lowercased()) else { throw .wrongKind }
        guard let zip = Self.opened(url) else { throw .unreadable }
        if kind == .epub {
            guard let book = LocalEPUB(archive: zip) else { throw .unreadable }
            if book.isEmpty { throw .empty }
            content = .book(book)
        } else {
            let pages = Self.pages(in: zip)
            if pages.isEmpty { throw .empty }
            if !pages.prefix(3).contains(where: { Self.data(of: $0, in: zip) != nil }) { throw .unreadable }
            content = .pages(pages)
        }
        (self.url, self.kind, self.zip) = (url, kind, zip)
    }

    private static func opened(_ url: URL) -> Archive? { try? Archive(url: url, accessMode: .read) as Archive }

    var epub: LocalEPUB? { if case .book(let book) = content { book } else { nil } }

    var details: ComicInfo? { epub?.comicInfo ?? ComicInfo(archive: zip) }

    var pageCount: Int {
        switch content {
        case .pages(let pages): pages.count
        case .book(let book): book.pageCount
        }
    }

    var isText: Bool { if case .text = epub?.layout { true } else { false } }

    func pictures(_ most: Int) -> [UIImage] {
        var paths: [String]
        switch content {
        case .pages(let pages): paths = pages.map(\.path).filter(Self.isPicture)
        case .book(let book):
            paths = if case .images(let pages) = book.layout { Array(pages.prefix(most)) } else { [] }
            if paths.isEmpty { paths = [book.coverPath].compactMap(\.self) }
        }
        return Array(paths.lazy.compactMap { data(at: $0).flatMap(UIImage.init(data:)) }.prefix(most))
    }

    var cover: (data: Data, kind: String)? {
        let path: String? = switch content {
        case .pages(let pages): pages.map(\.path).first(where: Self.isPicture)
        case .book(let book): book.coverPath
        }
        guard let path, let data = data(at: path) else { return nil }
        return (data, Self.isPicture(path) ? Self.kind(of: path) : "jpg")
    }

    private func data(at path: String) -> Data? {
        if case .pages(let pages) = content { return pages.first { $0.path == path }.flatMap { Self.data(of: $0, in: zip) } }
        return LocalEPUB.data(at: path, in: zip)
    }

    private static func data(of entry: ZIPFoundation.Entry, in zip: Archive) -> Data? {
        var data = Data()
        return (try? zip.extract(entry, skipCRC32: true) { data.append($0) }) == nil ? nil : data
    }

    static func pages(of url: URL) -> [HonbakoKit.Page] {
        if LocalEPUB.isEPUB(url) { return LocalEPUB.pages(of: url) }
        guard let zip = opened(url) else { return [] }
        let notes = notes(in: zip)
        return pages(in: zip).enumerated().map { index, entry in
            HonbakoKit.Page(.packed(entry.path, in: url), note: notes[index + 1])
        }
    }

    private static func pages(in zip: Archive) -> [ZIPFoundation.Entry] {
        zip.filter { entry in
            let name = (entry.path as NSString).lastPathComponent.lowercased(), kind = kind(of: name)
            guard entry.type == .file, !name.hasPrefix("."), !name.hasSuffix("desc.txt") else { return false }
            return pictureKinds.contains(kind) || textKinds.contains(kind)
        }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private static func notes(in zip: Archive) -> [Int: String] {
        let mark = ".desc.txt"
        return zip.reduce(into: [:]) { notes, entry in
            let name = (entry.path as NSString).lastPathComponent.lowercased()
            guard entry.type == .file, name.hasSuffix(mark), let page = Int(name.dropLast(mark.count)),
                  let data = data(of: entry, in: zip), let text = String(data: data, encoding: .utf8) else { return }
            notes[page] = text
        }
    }
}

struct PickedFile: Hashable, Identifiable, Sendable {
    let url: URL
    let kind: BookFile.Kind, pageCount: Int, pictures: [UIImage], details: ComicInfo?
    let isText: Bool

    var id: URL { url }
    var name: String { url.lastPathComponent }

    static func refusal(of chosen: URL) -> String {
        let isAllowed = chosen.startAccessingSecurityScopedResource()
        defer { if isAllowed { chosen.stopAccessingSecurityScopedResource() } }
        let start = try? FileHandle(forReadingFrom: chosen).read(upToCount: 4)
        return NSLocalizedString(start == Data("Rar!".utf8) ? "import.failed.rar" : "import.failed.message")
    }

    @concurrent
    static func look(at chosen: URL) async -> PickedFile? {
        let isAllowed = chosen.startAccessingSecurityScopedResource()
        defer { if isAllowed { chosen.stopAccessingSecurityScopedResource() } }
        let isFolder = LocalEPUB.isEPUB(chosen) && chosen.isDirectory
        guard let url = isFolder ? try? LocalEPUB.packagedFolder(chosen) : chosen, let file = try? BookFile(url) else { return nil }
        return PickedFile(url: url, kind: file.kind, pageCount: file.pageCount, pictures: file.pictures(3), details: file.details, isText: file.isText)
    }
}
