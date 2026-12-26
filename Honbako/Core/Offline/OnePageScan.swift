import CryptoKit
import Foundation
import HonbakoKit
import ZIPFoundation

enum OnePageScan {
    struct Chapter {
        let location: URL
        let identifier: ChapterIdentifier
        let manga: HonbakoKit.Manga
        let chapter: HonbakoKit.Chapter
    }

    static func isClosedNotice(_ pages: [HonbakoKit.Page]) -> Bool {
        guard pages.count == 1, case let .at(url, _) = pages[0].leaf else { return false }
        let name = url.lastPathComponent.lowercased()
        return name.contains("maintenance") || name.contains("maintainance")
    }

    static func seriesFolders(in root: URL) -> Set<String> {
        var folders: Set<String> = []
        for source in root.files where source.isDirectory {
            for series in source.files where !OfflineShelf(root: root).names(in: series).isEmpty {
                folders.insert(source.lastPathComponent + "/" + series.lastPathComponent)
            }
        }
        return folders
    }

    static func folder(of series: MangaIdentifier) -> String {
        series.sourceKey.asFileName + "/" + series.mangaKey.asFileName
    }

    nonisolated static func placeholderChapters(in root: URL) -> [Chapter] {
        Dictionary(grouping: onePageChapters(in: root), by: \.digest).values
            .filter { $0.count > 1 }.flatMap { $0.map(\.chapter) }
            .sorted { $0.location.path < $1.location.path }
    }

    nonisolated static func onePageChapters(in root: URL) -> [(chapter: Chapter, digest: String)] {
        var found: [(chapter: Chapter, digest: String)] = []
        for source in root.files where source.isDirectory {
            for series in source.files where series.isDirectory {
                for entry in series.files where !entry.lastPathComponent.hasPrefix(OfflineShelf.unfinishedMark) {
                    guard let (digest, info) = singlePage(of: entry), let manga = info.book, let chapter = info.chapter
                    else { continue }
                    let id = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
                    found.append((Chapter(location: entry, identifier: id, manga: manga, chapter: chapter), digest))
                }
            }
        }
        return found.sorted { $0.chapter.location.path < $1.chapter.location.path }
    }

    private static func singlePage(of entry: URL) -> (String, ComicInfo)? {
        if entry.isDirectory {
            let pages = entry.files.filter {
                !$0.isDirectory && BookFile.pictureKinds.contains($0.pathExtension.lowercased())
            }
            guard pages.count == 1, let data = try? Data(contentsOf: pages[0]),
                  let info = ComicInfo(folder: entry) else { return nil }
            return (digest(data), info)
        }
        guard entry.pathExtension.lowercased() == "cbz",
              let archive = try? Archive(url: entry, accessMode: .read) else { return nil }
        let pages = archive.filter {
            $0.type == .file && !($0.path as NSString).lastPathComponent.hasPrefix(".")
                && BookFile.pictureKinds.contains(($0.path as NSString).pathExtension.lowercased())
        }
        guard pages.count == 1, let info = ComicInfo(archive: archive) else { return nil }
        var data = Data()
        guard (try? archive.extract(pages[0]) { data.append($0) }) != nil else { return nil }
        return (digest(data), info)
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
