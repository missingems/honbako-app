#if DEBUG
import HonbakoKit
import UIKit

enum HonbakoDebugCatalog {
    static let sourceKey = "debug.catalog"
    static let titleCount = 600
    static let pageSize = 30

    static var isEnabled: Bool { ProcessInfo.processInfo.environment["HONBAKO_DEBUG_CATALOG"] != nil }

    static let source = HonbakoKit.Source(
        key: sourceKey, name: "Sample Catalog", version: 1, contentRating: .safe,
        fixedFilters: [
            .init("sort", "Sort", .sort(["Title", "Recently Added", "Chapters"], initial: .init(index: 1, ascending: false))),
            .init("status", "Status", .pickOne(HonbakoKit.Filter.Option.named(["Any", "Ongoing", "Completed"]))),
            .init("genre", "Genres", .pickAny(HonbakoKit.Filter.Option.named(genres), canExclude: true)),
            .init("colour", "In Colour", .pickOne(HonbakoKit.Filter.Option.named(["Any", "Colour", "Black and White"]))),
        ],
        provider: Shop())

    static let genres = ["Action", "Adventure", "Comedy", "Drama", "Fantasy", "Mystery", "Romance", "Science Fiction", "Slice of Life"]
    private static let first = ["Lantern", "Paper", "Quiet", "Silver", "Hollow", "Cedar", "Amber", "Northern", "Velvet",
                                "Glass", "Harbor", "Iron", "Copper", "Winter", "Distant", "Crimson"]
    private static let second = ["Garden", "Signal", "Orchard", "Station", "Archive", "Tide", "Workshop", "Bridge",
                                 "Atlas", "Choir", "Lighthouse", "Comet", "Market", "Meadow"]

    struct Entry {
        let index: Int
        let title: String
        let genres: [String]
        let completed: Bool
        let colour: Bool
    }

    static let entries: [Entry] = (0..<titleCount).map { index in
        let title = "\(first[index % first.count]) \(second[(index / first.count + index) % second.count]) \(index / 40 + 1)"
        let picked = genres.indices.filter { (index * 7 + $0 * 3) % 5 == 0 }.map { genres[$0] }
        return Entry(index: index, title: title, genres: picked, completed: index % 3 == 0, colour: index % 4 == 1)
    }

    actor Shop: HonbakoKit.SourceProvider {
        nonisolated var offersListings: Bool { true }
        private var coverBases: [URL] = []

        func availableListings() async throws -> [HonbakoKit.Listing] {
            [.init(id: "popular", name: "Popular"), .init(id: "latest", name: "Latest")]
        }

        func browseBooks(listing: HonbakoKit.Listing, page: Int) async throws -> HonbakoKit.BookBatch {
            let ordered = listing.id == "latest" ? Array(entries.reversed())
                : entries.sorted { ($0.index * 37) % titleCount < ($1.index * 37) % titleCount }
            return try await result(ordered, page: page)
        }

        func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
            var shown = entries
            let query = query?.trimmingCharacters(in: .whitespaces) ?? ""
            if !query.isEmpty { shown = shown.filter { $0.title.localizedStandardContains(query) } }
            var sort = SortChoice(index: 1, ascending: false)
            for filter in filters {
                switch filter {
                case .sort(let value): sort = value
                case .select("status", let value) where value != "Any":
                    shown = shown.filter { $0.completed == (value == "Completed") }
                case .multiselect("genre", let included, let excluded):
                    shown = shown.filter { entry in
                        included.allSatisfy(entry.genres.contains) && !excluded.contains(where: entry.genres.contains)
                    }
                case .select("colour", let value) where value != "Any":
                    shown = shown.filter { $0.colour == (value == "Colour") }
                default: break
                }
            }
            switch sort.index {
            case 0: shown.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            case 2: shown.sort { ($0.index % 23) < ($1.index % 23) }
            default: break
            }
            if !sort.ascending, sort.index != 1 { shown.reverse() }
            if sort.index == 1, sort.ascending { shown.reverse() }
            return try await result(shown, page: page)
        }

        private func result(_ entries: [Entry], page: Int) async throws -> HonbakoKit.BookBatch {
            try await Task.sleep(for: .milliseconds(350))
            let start = (page - 1) * pageSize
            guard start < entries.count else { return .init(entries: [], hasNextPage: false) }
            let slice = entries[start..<min(entries.count, start + pageSize)]
            var mangas: [HonbakoKit.Manga] = []
            for entry in slice {
                mangas.append(.init(sourceKey: sourceKey, key: "sample-\(entry.index)", title: entry.title,
                                    cover: try cover(for: entry.index)?.absoluteString,
                                    authors: ["Sample Author \(entry.index % 9 + 1)"],
                                    tags: entry.genres, contentRating: .safe, status: entry.completed ? .completed : .ongoing))
            }
            return .init(entries: mangas, hasNextPage: start + pageSize < entries.count)
        }

        private func cover(for index: Int) throws -> URL? {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("HonbakoDebugCatalog", isDirectory: true)
            let launch = ProcessInfo.processInfo.environment["HONBAKO_DEBUG_CATALOG_RUN"] ?? "0"
            let file = folder.appendingPathComponent("cover-\(launch)-\(index).jpg")
            if FileManager.default.fileExists(atPath: file.path) { return file }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if coverBases.isEmpty { coverBases = try (0..<24).map { try makeBase($0, in: folder) } }
            try FileManager.default.copyItem(at: coverBases[index % coverBases.count], to: file)
            return file
        }

        private func makeBase(_ index: Int, in folder: URL) throws -> URL {
            let size = CGSize(width: 1000, height: 1500)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let hue = CGFloat(index) / 24
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                let colors = [UIColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1).cgColor,
                              UIColor(hue: (hue + 0.15).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.35, alpha: 1).cgColor]
                let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])!
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
                for ring in 0..<6 {
                    UIColor.white.withAlphaComponent(0.12).setStroke()
                    let inset = CGFloat(ring) * 70 + 120
                    let path = UIBezierPath(ovalIn: CGRect(x: inset, y: inset + 200, width: size.width - inset * 2, height: size.width - inset * 2))
                    path.lineWidth = 18
                    path.stroke()
                }
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                ("No. \(index + 1)" as NSString).draw(in: CGRect(x: 0, y: 1180, width: size.width, height: 200), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 150, weight: .heavy), .foregroundColor: UIColor.white, .paragraphStyle: style,
                ])
            }
            let file = folder.appendingPathComponent("base-\(index).jpg")
            try image.jpegData(compressionQuality: 0.9)?.write(to: file)
            return file
        }

        func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga {
            try await Task.sleep(for: .milliseconds(250))
            guard needsChapters, let index = Int(manga.key.dropFirst("sample-".count)) else { return manga }
            var manga = manga
            manga.chapters = (1...(index * 13 % 240 + 1)).reversed().map { .init(key: "\($0)", chapterNumber: Float($0)) }
            return manga
        }
        func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] {
            let index = Int(manga.key.dropFirst("sample-".count)) ?? 0
            return try (0..<12).compactMap { page in try cover(for: (index + page) % titleCount).map { .init(.at($0)) } }
        }
    }
}

@MainActor
final class HonbakoScrollHitchProbe: NSObject {
    static var seconds: Double? {
        ProcessInfo.processInfo.environment["HONBAKO_DEBUG_SCROLL_PROBE"].flatMap(Double.init)
    }

    private static var running: HonbakoScrollHitchProbe?
    private var link: CADisplayLink?
    private weak var scrollView: UIScrollView?
    private var last: CFTimeInterval = 0
    private var started: CFTimeInterval = 0
    private var hitch: CFTimeInterval = 0
    private var frames = 0
    private var held = 0
    private var worst: CFTimeInterval = 0
    private var work: [Double] = []
    private var lastWork = 0.0
    private var processStart = 0.0
    private let duration: Double
    private let speed: CGFloat = 1800
    private var direction: CGFloat = 1

    private init(duration: Double) { self.duration = duration }

    static func startIfRequested(after delay: Duration = .seconds(1)) {
        guard running == nil, let seconds else { return }
        let probe = HonbakoScrollHitchProbe(duration: seconds)
        running = probe
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            probe.begin()
        }
    }

    private func begin() {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        scrollView = windows.flatMap { Self.scrollViews(in: $0) }
            .filter(Self.isShown)
            .max { $0.contentSize.height < $1.contentSize.height }
        guard scrollView != nil else { print("HonbakoScrollHitchProbe: no scroll view"); return }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = .init(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private static func scrollViews(in view: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height * 1.5 { found.append(scroll) }
        for sub in view.subviews { found += scrollViews(in: sub) }
        return found
    }

    private static func isShown(_ view: UIView) -> Bool {
        var current: UIView? = view
        while let node = current {
            if node.isHidden || node.alpha < 0.01 || node.layer.opacity < 0.01 { return false }
            current = node.superview
        }
        return true
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let scrollView else { finish(); return }
        let expected = link.targetTimestamp - link.timestamp
        if last == 0 {
            last = link.timestamp
            started = link.timestamp
            lastWork = HonbakoLoadProbe.mainThreadWork
            processStart = HonbakoLoadProbe.processWork
            return
        }
        let elapsed = link.timestamp - last
        last = link.timestamp
        frames += 1
        let worked = HonbakoLoadProbe.mainThreadWork
        work.append(worked - lastWork)
        lastWork = worked
        if elapsed > expected * 1.5 {
            held += 1
            hitch += elapsed - expected
            worst = max(worst, elapsed)
        }
        let maximum = max(0, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        var y = scrollView.contentOffset.y + speed * direction * CGFloat(elapsed)
        if y >= maximum { y = maximum; direction = -1 }
        if y <= -scrollView.adjustedContentInset.top { y = -scrollView.adjustedContentInset.top; direction = 1 }
        scrollView.contentOffset.y = y
        if link.timestamp - started >= duration { finish() }
    }

    private func dumpLayers() {
        guard ProcessInfo.processInfo.environment["HONBAKO_DEBUG_LAYER_DUMP"] != nil else { return }
        var counts: [String: (Int, CGFloat)] = [:]
        func walk(_ layer: CALayer, _ path: String) {
            if let contents = layer.contents {
                let type = CFCopyTypeIDDescription(CFGetTypeID(contents as CFTypeRef)) as String? ?? "?"
                if type != "CGImage" {
                    let key = "\(type) \(String(describing: Swift.type(of: layer))) delegate=\(layer.delegate.map { String(describing: Swift.type(of: $0)) } ?? "-") \(path)"
                    let area = layer.bounds.width * layer.bounds.height
                    counts[key] = ((counts[key]?.0 ?? 0) + 1, max(counts[key]?.1 ?? 0, area))
                }
            }
            let name = layer.delegate.map { String(describing: Swift.type(of: $0)) } ?? String(describing: Swift.type(of: layer))
            for sub in layer.sublayers ?? [] { walk(sub, String((path + ">" + name).suffix(160))) }
        }
        for window in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows) { walk(window.layer, "") }
        for (key, value) in counts.sorted(by: { $0.value.1 > $1.value.1 }).prefix(25) { print("LAYER \(value.0) area=\(Int(value.1)) \(key)") }
    }

    private func finish() {
        dumpLayers()
        link?.invalidate()
        link = nil
        let total = max(0.001, last - started)
        let sorted = work.sorted()
        func share(_ part: Double) -> Double { sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * part))] }
        let result: [String: Double] = [
            "mainMsPerSecond": work.reduce(0, +) / total, "allMsPerSecond": (HonbakoLoadProbe.processWork - processStart) / total,
            "frameP50": share(0.5), "frameP95": share(0.95), "frameP99": share(0.99), "frameMax": sorted.last ?? 0,
            "framesOver8": Double(work.filter { $0 > 8.3 }.count) / total,
            "seconds": total, "frames": Double(frames), "heldFrames": Double(held),
            "hitchMsPerSecond": hitch * 1000 / total, "worstFrameMs": worst * 1000,
            "contentHeight": Double(scrollView?.contentSize.height ?? 0),
        ]
        print("HonbakoScrollHitchProbe: \(result)")
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]) {
            try? data.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("scroll-probe.json"))
        }
    }
}
#endif
