import CryptoKit
import Foundation
import HonbakoKit
import Nuke

actor HonbakoKeptPageLists {
    static let limit = 60
    static let lifetime: TimeInterval = 7 * 24 * 60 * 60

    private struct Kept: Codable {
        struct Page: Codable {
            let url: URL
            let context: [String: String]?
        }
        let stored: Date
        let pages: [Page]
    }

    private static let headersExtension = "headers"

    static let folder = URL.cachesDirectory.appendingPathComponent("HonbakoPageLists", isDirectory: true)

    static func headersFile(sourceKey: String, version: String) -> URL {
        folder.appendingPathComponent("\(name(sourceKey))-\(name(version))").appendingPathExtension(headersExtension)
    }

    private let directory: URL
    private let limit: Int

    init(directory: URL = folder, limit: Int = HonbakoKeptPageLists.limit) {
        self.directory = directory
        self.limit = max(1, limit)
    }

    func list(for key: HonbakoChapterPageListCache.Key, now: Date = .now) -> [HonbakoKit.Page]? {
        let file = file(for: key)
        guard let data = try? Data(contentsOf: file), let kept = try? JSONDecoder().decode(Kept.self, from: data) else { return nil }
        guard abs(now.timeIntervalSince(kept.stored)) < Self.lifetime, kept.pages.count > 1 else {
            file.erase()
            return nil
        }
        return kept.pages.map { .init(.at($0.url, $0.context)) }
    }

    func keep(_ pages: [HonbakoKit.Page], for key: HonbakoChapterPageListCache.Key, now: Date = .now) {
        guard !Task.isCancelled else { return }
        let file = file(for: key), changing = changingMark(for: key.sourceKey)
        guard !Self.mayBeStandIn(pages) else { return }
        guard Self.isKeepable(pages) else { return file.erase() }
        if let marked = try? changing.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
            guard now.timeIntervalSince(marked) >= Self.lifetime else { return }
            changing.erase()
        }
        if let last = list(for: key, now: now), Self.givesNewAddresses(last, pages) {
            forget(sourceKey: key.sourceKey)
            directory.makeFolder()
            try? Data().write(to: changing)
            return
        }
        let kept = Kept(stored: now, pages: pages.compactMap { page in
            guard case .at(let url, let context) = page.leaf else { return nil }
            return .init(url: url, context: context)
        })
        guard let data = try? JSONEncoder().encode(kept) else { return }
        directory.makeFolder()
        try? data.write(to: file, options: .atomic)
        dropOldest()
    }

    func remove(_ key: HonbakoChapterPageListCache.Key) { file(for: key).erase() }

    func forget(sourceKey: String) {
        let prefix = Self.name(sourceKey)
        for file in directory.files where file.lastPathComponent.hasPrefix(prefix) { file.erase() }
    }

    func dropOld(now: Date = .now) {
        func isOld(_ file: URL) -> Bool {
            guard let written = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return false }
            return abs(now.timeIntervalSince(written)) >= Self.lifetime
        }
        func source(_ file: URL) -> Substring { file.lastPathComponent.prefix(Self.nameLength) }
        let files = directory.files
        var sources: Set<Substring> = []
        for file in files where file.pathExtension != Self.headersExtension {
            if isOld(file) { file.erase() } else if file.pathExtension == "json" { sources.insert(source(file)) }
        }
        for file in files where file.pathExtension == Self.headersExtension && isOld(file) && !sources.contains(source(file)) {
            file.erase()
        }
    }

    private func dropOldest() {
        let files = directory.filesNewestFirst.filter { $0.pathExtension == "json" }
        for file in files.dropFirst(limit) { file.erase() }
    }

    private func file(for key: HonbakoChapterPageListCache.Key) -> URL {
        let chapter = [String(key.sourceVersion), key.mangaKey, key.chapterKey, key.language].joined(separator: "\u{1F}")
        return directory.appendingPathComponent("\(Self.name(key.sourceKey))-\(Self.name(chapter)).json")
    }

    private func changingMark(for sourceKey: String) -> URL {
        directory.appendingPathComponent(Self.name(sourceKey) + ".changing")
    }

    private static let nameLength = 32

    private static func name(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(nameLength / 2).map { String(format: "%02x", $0) }.joined()
    }

    static func mayBeStandIn(_ pages: [HonbakoKit.Page]) -> Bool { pages.count == 1 }

    static func isKeepable(_ pages: [HonbakoKit.Page]) -> Bool {
        !pages.isEmpty && pages.allSatisfy { page in
            guard case .at(let url, let context) = page.leaf else { return false }
            return isPlain(url) && isPlain(context ?? [:], of: url)
        }
    }

    private static let plainQueries: Set<String> = ["v", "ver", "version", "w", "width", "h", "height", "q", "quality",
                                                    "page", "format", "fm", "type", "convert"]

    static func isPlain(_ url: URL) -> Bool {
        guard ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: true), parts.user == nil, parts.password == nil,
              !parts.path.split(separator: "/").contains(where: { $0.hasPrefix("eyJ") }) else { return false }
        return (parts.queryItems ?? []).allSatisfy { plainQueries.contains($0.name.lowercased()) && ($0.value ?? "").count <= 16 }
    }

    private static func isPlain(_ context: PageContext, of url: URL) -> Bool {
        guard !context.isEmpty else { return true }
        #if HONBAKO_JAVA_EXTENSIONS
        return JavaExtensionRunner.isPlainContext(context, of: url)
        #else
        return false
        #endif
    }

    static func givesNewAddresses(_ last: [HonbakoKit.Page], _ pages: [HonbakoKit.Page]) -> Bool {
        let addresses = Set(last.compactMap(\.address))
        return last.count == pages.count && !pages.contains { $0.address.map(addresses.contains) ?? false }
    }

    static func holdsPicture(at url: URL) -> Bool { ImagePipeline.shared.cache.containsData(for: ImageRequest(url: url)) }
}

extension HonbakoKit.Page {
    var address: URL? { if case .at(let url, _) = leaf { url } else { nil } }
}

struct HonbakoPageListChange: Sendable {
    static let notification = Notification.Name("Honbako.Reader.PageListChanged")

    let key: HonbakoChapterPageListCache.Key
    let shown: [URL?]
    let listed: [HonbakoKit.Page]
    let common: Int

    init(key: HonbakoChapterPageListCache.Key, shown: [HonbakoKit.Page], listed: [HonbakoKit.Page]) {
        self.key = key
        self.shown = shown.map(\.address)
        self.listed = listed
        common = zip(shown, listed).prefix { $0.address == $1.address }.count
    }

    var endIsShown: Bool {
        guard let last = listed.last?.address else { return false }
        return shown.contains(last)
    }

    func keepsPlace(_ page: Int) -> Bool {
        guard page >= 1, page <= shown.count, page <= listed.count else { return false }
        return common >= min(page + 1, shown.count, listed.count)
    }

    func isShown(by pages: [ChapterPage]) -> Bool {
        pages.count == shown.count && zip(pages, shown).allSatisfy { page, address in
            if case .at(let url, _) = page.content { url == address } else { address == nil }
        }
    }
}
