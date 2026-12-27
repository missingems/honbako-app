import Foundation

struct SeriesFolder {
    static var documents: URL { URL.documentsDirectory }
    static var all: URL { documents.appendingPathComponent("Local", isDirectory: true) }

    let url: URL

    init(_ url: URL) { self.url = url }

    init(of id: String) {
        let folder = Self.all.appendingPathComponent(Self.name(for: id), isDirectory: true)
        folder.makeFolder()
        url = Self.all.files.first { $0.lastPathComponent.normalized == id && $0.isDirectory } ?? folder
    }

    static func existing(_ id: String) -> SeriesFolder? {
        let folder = all.files.first { $0.lastPathComponent.normalized == id && $0.isDirectory }
            ?? all.appendingPathComponent(name(for: id), isDirectory: true)
        return folder.isDirectory ? SeriesFolder(folder) : nil
    }

    static func book(at path: String) -> URL? {
        let file = documents.appendingPathComponent(path).standardizedFileURL
        guard file.path.hasPrefix(all.standardizedFileURL.path + "/"),
              BookFile.Kind(rawValue: file.pathExtension.lowercased()) != nil, file.exists, !file.isDirectory else { return nil }
        return file
    }

    static func id(for name: String, isSaved: Bool) -> String {
        let isPlain = !name.contains("/") && !leadsAway(name)
        return isPlain || (isSaved && !leadsAway(name)) ? name : name.asFileName.normalized
    }

    static func name(for id: String) -> String { leadsAway(id) ? id.asFileName : id }

    static func leadsAway(_ id: String) -> Bool {
        let steps = id.split(separator: "/", omittingEmptySubsequences: false)
        return id.isEmpty || id.contains("\0") || steps.first == "" || steps.contains(".") || steps.contains("..")
    }

    var books: [URL] {
        url.files.filter { BookFile.Kind(rawValue: $0.pathExtension.lowercased()) != nil && !$0.isDirectory }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func take(_ file: URL, as name: String) throws(BookFile.Problem) -> URL {
        let places = (0...).lazy.map { url.appendingPathComponent(($0 == 0 ? name : "\(name) (\($0))") + "." + file.pathExtension) }
        guard let place = places.first(where: { !$0.exists }) else { throw .notCopied }
        guard (try? FileManager.default.copyItem(at: file, to: place)) != nil else {
            place.erase()
            throw .notCopied
        }
        return place
    }

    func removeIfEmpty() { if url.files(hidden: true).isEmpty { url.erase() } }

    func removeIfBookless() {
        guard books.isEmpty else { return }
        for kind in BookFile.pictureKinds { url.appendingPathComponent("cover." + kind).erase() }
        removeIfEmpty()
    }

    var cover: URL? {
        BookFile.pictureKinds.sorted().lazy.map { url.appendingPathComponent("cover." + $0) }.first(where: \.exists)
    }

    func keepCover(_ data: Data, kind: String) -> URL? {
        let file = url.appendingPathComponent("cover." + kind)
        return (try? data.write(to: file, options: .atomic)) == nil ? nil : file
    }

    func makeCover() -> URL? {
        guard let first = books.first, let cover = (try? BookFile(first))?.cover else { return nil }
        return keepCover(cover.data, kind: cover.kind)
    }

    var coverSource: String {
        guard let first = books.first else { return "" }
        let facts = try? first.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return "\(first.lastPathComponent)|\(facts?.fileSize ?? 0)|\(facts?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
    }
}

final class FolderWatch: Sendable {
    private let task: Task<Void, Never>

    init(_ folder: URL, _ didChange: @escaping @Sendable () async -> Void) {
        task = Task {
            var isNew = false
            while !Task.isCancelled {
                folder.makeFolder()
                guard let changes = Self.changes(in: folder) else { return }
                if isNew { await didChange() }
                for await _ in changes { await didChange() }
                isNew = true
            }
        }
    }

    deinit { task.cancel() }

    private static func changes(in folder: URL) -> AsyncStream<Void>? {
        let file = open(folder.path(percentEncoded: false), O_EVTONLY)
        guard file >= 0 else { return nil }
        let events = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: [.write, .delete, .rename], queue: .global(qos: .utility))
        nonisolated(unsafe) let source = events
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { stream in
            source.setEventHandler {
                stream.yield()
                if !source.data.isDisjoint(with: [.delete, .rename]) { stream.finish() }
            }
            source.setCancelHandler { close(file) }
            stream.onTermination = { _ in source.cancel() }
            source.resume()
        }
    }
}
