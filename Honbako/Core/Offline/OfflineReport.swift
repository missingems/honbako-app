import Foundation
import HonbakoKit
import ZIPFoundation

enum OfflineReport {
    static func make(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter, readerSource: HonbakoKit.Source?) async -> String {
        var lines: [String] = []
        let info = Bundle.main.infoDictionary ?? [:]
        lines.append("Honbako \(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))")
        lines.append("Series: \(manga.title) [\(manga.sourceKey)] \(manga.key)")
        lines.append("Chapter: \(chapter.title ?? "-") \(chapter.key) number \(chapter.chapterNumber.map { String($0) } ?? "-")")
        lines.append("Reader source: \(describe(readerSource))")
        let queueSource = await SourceList.shared.source(manga.sourceKey)
        lines.append("Download source: \(describe(queueSource))"
            + (readerSource != nil && queueSource === readerSource ? " (same)" : ""))

        let id = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
        lines.append("Status: \(await OfflineKeeper.shared.state(of: id))")
        let saved = OfflineShelf.device.pages(of: id)
        lines.append("Saved pages: \(saved.count)")
        lines.append(contentsOf: savedFiles(id).prefix(25).map { "  \($0)" })

        for (label, source) in [("Reader", readerSource), ("Download", queueSource)] {
            guard let source else { lines.append("\(label) page list: no source"); continue }
            do {
                let pages = try await source.loadPages(manga: manga, chapter: chapter)
                lines.append("\(label) page list: \(pages.count) pages")
                for page in [pages.first, pages.last].compactMap({ $0 }) {
                    if case let .at(url, _) = page.leaf { lines.append("  \(url.host() ?? "-")\(url.path())") }
                }
            } catch {
                lines.append("\(label) page list failed: \(String(describing: error).prefix(300))")
            }
            if source === readerSource && source === queueSource { break }
        }
        return lines.joined(separator: "\n")
    }

    private static func describe(_ source: HonbakoKit.Source?) -> String {
        guard let source else { return "none" }
        return "\(source.name) [\(source.key)] v\(source.version) \(type(of: source.provider))"
    }

    private static func savedFiles(_ id: ChapterIdentifier) -> [String] {
        let folder = OfflineShelf.device.place(of: id), archive = OfflineShelf.device.archive(of: id)
        if let zip = try? Archive(url: archive, accessMode: .read) {
            return ["archive \(archive.lastPathComponent)"] + zip.map { "\($0.path) \($0.uncompressedSize) bytes" }.sorted()
        }
        guard folder.isDirectory else { return ["nothing saved at \(folder.lastPathComponent)"] }
        return ["folder \(folder.lastPathComponent)"] + folder.files.map { file in
            "\(file.lastPathComponent) \((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) bytes"
        }.sorted()
    }
}
