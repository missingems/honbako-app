import CryptoKit
import UIKit

struct ReaderTextLayout: Sendable {
    struct ContentsEntry: Equatable, Sendable {
        let title: String
        let page: Int
    }

    let pages: [TextSheet]
    let contents: [ContentsEntry]

    struct Source: Equatable, Sendable {
        let text: String
        let pageSize: CGSize
        let style: TypeStyle
        let ink: UIColor
        var boldText = false
    }

    static func make(_ source: Source, atOnce: Int = max(1, ProcessInfo.processInfo.activeProcessorCount - 1),
                     keepingIn cache: ReaderTextLayoutCache = .shared) async -> Self? {
        let parts = ReaderTextContents.decode(source.text)?.filter { !$0.markdown.isEmpty }
        let texts = parts?.map(\.markdown) ?? [source.text]
        let known = ReaderTextPageLengths.read(for: source).flatMap { $0.count == texts.count ? $0 : nil }
        var laid = [[TextSheet]](repeating: [], count: texts.count)
        await withTaskGroup(of: (index: Int, pages: [TextSheet]).self) { group in
            var waiting = texts.indices.sorted { texts[$0].utf8.count > texts[$1].utf8.count }.makeIterator()
            func startNext() {
                guard let index = waiting.next() else { return }
                group.addTask {
                    (index, Typesetter(style: source.style, ink: source.ink)
                        .sheets(of: texts[index], on: source.pageSize, lengths: known?[index]))
                }
            }
            for _ in 0..<max(1, atOnce) { startNext() }
            for await done in group {
                laid[done.index] = done.pages
                if !Task.isCancelled { startNext() }
            }
        }
        guard !Task.isCancelled else { return nil }
        let layout = numbered(laid, titles: parts?.map(\.title))
        cache.keep(layout, for: source)
        let lengths = laid.map { $0.map(\.range.length) }
        if lengths != known { ReaderTextPageLengths.write(lengths, for: source) }
        return layout
    }

    private static func numbered(_ parts: [[TextSheet]], titles: [String]?) -> Self {
        var pages: [TextSheet] = []
        pages.reserveCapacity(parts.reduce(0) { $0 + $1.count })
        var contents: [ContentsEntry] = []
        var offset = 0
        for (index, part) in parts.enumerated() where !part.isEmpty {
            if let titles { contents.append(.init(title: titles[index], page: pages.count)) }
            for page in part {
                pages.append(TextSheet(index: pages.count, text: page.text,
                                       range: NSRange(location: offset + page.range.location, length: page.range.length)))
            }
            offset += part.last.map { NSMaxRange($0.range) } ?? 0
        }
        return Self(pages: pages, contents: contents)
    }
}

final class ReaderTextLayoutCache: @unchecked Sendable {
    static let shared = ReaderTextLayoutCache()

    private var kept: [(source: ReaderTextLayout.Source, layout: ReaderTextLayout, bytes: Int)] = []
    private let lock = NSLock()
    private let most = 3
    private let limit: Int

    init(limit: Int = 48 << 20, center: NotificationCenter = .default) {
        self.limit = limit
        _ = center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in
            self?.removeAll()
        }
    }

    func layout(for source: ReaderTextLayout.Source) -> ReaderTextLayout? {
        lock.withLock {
            guard let index = kept.firstIndex(where: { $0.source == source }) else { return nil }
            let found = kept.remove(at: index)
            kept.insert(found, at: 0)
            return found.layout
        }
    }

    func keep(_ layout: ReaderTextLayout, for source: ReaderTextLayout.Source) {
        let bytes = Self.bytes(of: layout, for: source)
        lock.withLock {
            kept.removeAll { $0.source == source }
            guard bytes <= limit else { return }
            kept.insert((source, layout, bytes), at: 0)
            while kept.count > most || kept.reduce(0, { $0 + $1.bytes }) > limit { kept.removeLast() }
        }
    }

    func removeAll() { lock.withLock { kept = [] } }

    static func bytes(of layout: ReaderTextLayout, for source: ReaderTextLayout.Source) -> Int {
        var bytes = source.text.utf8.count
        for page in layout.pages {
            let content = page.text
            bytes += 2 * content.length
            content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.length),
                                       options: .longestEffectiveRangeNotRequired) { value, _, _ in
                guard let picture = (value as? NSTextAttachment)?.image?.cgImage else { return }
                bytes += 4 * picture.width * picture.height
            }
        }
        return bytes
    }
}

enum ReaderTextPageLengths {
    static let leastPages = 40
    static let limit = 24

    private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("TextPageLengths", isDirectory: true)

    private static func file(for source: ReaderTextLayout.Source) -> URL? {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        let font = ReaderTextFont.font(for: source.style.face, size: source.style.size)
        let made = "1|\(build)|\(system)|\(Locale.preferredLanguages)|\(font.fontName)|\(source.boldText)|\(source.pageSize)|\(source.style)|"
        var hash = SHA256()
        hash.update(data: Data(made.utf8))
        hash.update(data: Data(source.text.utf8))
        let name = hash.finalize().prefix(16).map { String(format: "%02x", $0) }.joined()
        return folder?.appendingPathComponent(name).appendingPathExtension("json")
    }

    static func read(for source: ReaderTextLayout.Source) -> [[Int]]? {
        guard let file = file(for: source), let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode([[Int]].self, from: data)
    }

    static func write(_ lengths: [[Int]], for source: ReaderTextLayout.Source) {
        guard lengths.reduce(0, { $0 + $1.count }) >= leastPages, let folder, let file = file(for: source),
              let data = try? JSONEncoder().encode(lengths) else { return }
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        let kept = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        guard kept.count > limit else { return }
        func age(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        for old in kept.map({ ($0, age($0)) }).sorted(by: { $0.1 > $1.1 }).dropFirst(limit) { try? files.removeItem(at: old.0) }
    }
}
