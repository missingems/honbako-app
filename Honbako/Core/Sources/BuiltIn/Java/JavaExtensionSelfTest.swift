#if HONBAKO_APP && DEBUG
import HonbakoKit
import Foundation
import ZIPFoundation

enum JavaExtensionSelfTest {
    private struct Step: Encodable {
        let package: String
        let step: String
        let ok: Bool
        let detail: String
        let seconds: Double
    }

    static func runIfRequested() {
        guard let spec = ProcessInfo.processInfo.environment["HONBAKO_JAVA_SELFTEST"], !spec.isEmpty else { return }
        let targets = spec.split(separator: ",").compactMap { item -> (URL, String, Bool, String, Float?)? in
            let parts = item.split(separator: "|").map(String.init)
            guard parts.count >= 2, let url = URL(string: parts[0]) else { return nil }
            return (url, parts[1], parts.count > 2 && parts[2] == "apk", parts.count > 3 ? parts[3] : "solo",
                    parts.count > 4 ? Float(parts[4]) : nil)
        }
        Task.detached(priority: .utility) {
            var steps: [Step] = []
            let started = Date()
            func write() {
                struct Report: Encodable {
                    let runtimeAvailable: Bool
                    let limits: String
                    let elapsedSeconds: Double
                    let steps: [Step]
                }
                let report = Report(runtimeAvailable: JavaExtensionRuntime.isAvailable,
                                    limits: JavaExtensionRuntime.reportedLimits ?? "not reported: no limits (this bridge was built before them)",
                                    elapsedSeconds: Date().timeIntervalSince(started), steps: steps)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try? encoder.encode(report).write(to: URL.documentsDirectory.appending(path: "java-selftest.json"))
            }
            for (repositoryURL, packageName, convertingAPK, query, chapterNumber) in targets {
                func record<T>(_ name: String, _ work: () async throws -> T, _ describe: (T) -> String) async -> T? {
                    let start = Date()
                    do {
                        let value = try await work()
                        steps.append(.init(package: packageName, step: name, ok: true, detail: describe(value), seconds: Date().timeIntervalSince(start)))
                        write()
                        return value
                    } catch {
                        steps.append(.init(package: packageName, step: name, ok: false, detail: error.honbakoDescription(), seconds: Date().timeIntervalSince(start)))
                        write()
                        return nil
                    }
                }
                guard let repository = await record("repository", { try await JavaExtensionRepositories.add(url: repositoryURL) }, { "\($0.name): \($0.indexURL.absoluteString)" }),
                      let offers = await record("index", { try await JavaExtensionRepositories.offers(in: repository) }, { "\($0.count) extensions" }),
                      let offer = offers.first(where: { $0.package.packageName == packageName }),
                      let installed = await record("install", { try await JavaExtensionRepositories.install(offer, convertingAPK: convertingAPK) }, { "v\($0.versionName), \($0.sources.count) sources" })
                else { continue }
                await SourceList.shared.extensionsChanged()
                let visible = JavaExtensionSources.visible(installed, preferredLanguages: Locale.preferredLanguages)
                guard let info = visible.first(where: { ["en", "fr"].contains($0.language) }) ?? visible.first,
                      let source = await SourceList.shared.source(JavaExtensionSources.key(sourceID: info.id))
                else {
                    steps.append(.init(package: packageName, step: "source", ok: false, detail: "No source in Search", seconds: 0))
                    write()
                    continue
                }
                let runner = source.provider
                _ = await record("popular", { try await runner.browseBooks(listing: .init(id: "popular", name: ""), page: 1) },
                                 { "\(info.name) (\(info.language)): \($0.entries.count), first: \($0.entries.first?.title ?? "-")" })
                guard let search = await record("search", { try await runner.searchBooks(query: query, page: 1, filters: []) },
                                                { "\($0.entries.count), first: \($0.entries.first?.title ?? "-")" }),
                      let manga = search.entries.first,
                      let updated = await record("details+chapters", {
                          var best: HonbakoKit.Manga?
                          let ordered = search.entries.filter { $0.title.caseInsensitiveCompare(query) == .orderedSame }
                              + search.entries.filter { $0.title.caseInsensitiveCompare(query) != .orderedSame }
                          for entry in ordered.prefix(4) {
                              let candidate = try await runner.refreshBook(manga: entry, needsDetails: true, needsChapters: true)
                              best = best ?? candidate
                              if candidate.chapters?.isEmpty == false { return candidate }
                          }
                          return best ?? manga
                      }, { "\($0.title): \($0.chapters?.count ?? 0) chapters, \($0.tags?.count ?? 0) tags" }),
                      let chapter = chapterNumber.flatMap({ number in updated.chapters?.first(where: {
                          $0.chapterNumber == number || $0.title?.hasSuffix(" \(Int(number))") == true
                      }) })
                          ?? updated.chapters?.last,
                      let pages = await record("pages", { try await runner.loadPages(manga: updated, chapter: chapter) }, { "\($0.count) pages" }),
                      case let .at(pageURL, context) = pages.first?.leaf
                else { continue }
                let request = await source.imageRequest(for: pageURL, context: context)
                _ = await record("page image", {
                    let (data, response) = try await URLSession.shared.data(for: request, delegate: Redirects.Unsigned())
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard (200..<300).contains(status) else { throw SourceError.message("HTTP \(status)") }
                    guard response.mimeType?.hasPrefix("image/") == true else {
                        throw SourceError.message("Not an image: \(response.mimeType ?? "?"), \(data.count) bytes from \(response.url?.host ?? "?")")
                    }
                    return (data.count, response.mimeType ?? "?")
                }, { "\($0.0) bytes, \($0.1), headers: \(request.allHTTPHeaderFields?.keys.sorted().joined(separator: " ") ?? "")" })
                if chapterNumber != nil {
                    _ = await record("download", { try await download(updated, chapter) }, { $0 })
                    _ = await record("fix missing pages", { try await repair(updated, chapter) }, { $0 })
                    _ = await record("report", { await OfflineReport.make(manga: updated, chapter: chapter, readerSource: source) }, { $0 })
                    let others = Array((updated.chapters ?? []).filter { $0.key != chapter.key }.prefix(10))
                    await OfflineKeeper.shared.keep(others, of: updated)
                    try? await Task.sleep(for: .seconds(3))
                    _ = await record("page list during 10 downloads", {
                        let start = ContinuousClock.now
                        let pages = try await runner.loadPages(manga: updated, chapter: chapter)
                        return "\(pages.count) pages in \(start.duration(to: .now))"
                    }, { $0 })
                    await OfflineKeeper.shared.remove(others.map {
                        ChapterIdentifier(sourceKey: updated.sourceKey, mangaKey: updated.key, chapterKey: $0.key)
                    })
                }
                if let cover = manga.cover.flatMap(URL.init(string:)) {
                    let request = await source.imageRequest(for: cover, context: nil)
                    _ = await record("cover", {
                        let (data, response) = try await URLSession.shared.data(for: request, delegate: Redirects.Unsigned())
                        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                        guard (200..<300).contains(status) else { throw SourceError.message("HTTP \(status)") }
                    guard response.mimeType?.hasPrefix("image/") == true else {
                        throw SourceError.message("Not an image: \(response.mimeType ?? "?"), \(data.count) bytes from \(response.url?.host ?? "?")")
                    }
                        return data.count
                    }, { "\($0) bytes" })
                }
            }
            steps.append(.init(package: "-", step: "done", ok: true, detail: "", seconds: Date().timeIntervalSince(started)))
            write()
        }
    }

    @MainActor private static func repair(_ manga: HonbakoKit.Manga, _ chapter: HonbakoKit.Chapter) async throws -> String {
        let shelf = OfflineShelf.device
        let id = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
        let archive = shelf.archive(of: id)
        let folder = shelf.place(of: id)
        if archive.exists {
            try FileManager.default.unzipItem(at: archive, to: folder)
            try FileManager.default.removeItem(at: archive)
        }
        let images = folder.files.filter { BookFile.pictureKinds.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for image in images.dropFirst() { try FileManager.default.removeItem(at: image) }
        try FileManager.default.zipItem(at: folder, to: archive, shouldKeepParent: false)
        try FileManager.default.removeItem(at: folder)
        let before = shelf.pages(of: id).count
        let result = await MissingPages().fix(manga, chapters: [chapter])
        var after = 0
        let deadline = ContinuousClock.now.advanced(by: .seconds(180))
        while ContinuousClock.now < deadline {
            if shelf.has(id) {
                after = shelf.pages(of: id).count
                if after > 1 { break }
            }
            try await Task.sleep(for: .seconds(1))
        }
        guard after > 1 else { throw SourceError.message("before \(before) pages, \(result), after \(after) pages") }
        return "before \(before) pages, \(result), after \(after) pages"
    }

    @MainActor private static func download(_ manga: HonbakoKit.Manga, _ chapter: HonbakoKit.Chapter) async throws -> String {
        let shelf = OfflineShelf.device, job = OfflineJob(chapter, of: manga), id = job.id
        let desk = shelf.desks.appendingPathComponent("selftest", isDirectory: true)
        defer { desk.erase() }
        shelf.take([id])
        try shelf.put(try await ChapterSaver().save(job, on: desk) { _, _ in }, as: id)
        let pages = shelf.pages(of: id)
        guard !pages.isEmpty else { throw SourceError.message("No pages saved") }
        let folder = shelf.place(of: id)
        let sizes = folder.files.filter { BookFile.pictureKinds.contains($0.pathExtension) }
            .compactMap { (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize }
        return "\(chapter.title ?? "-") (number \(chapter.chapterNumber.map { String($0) } ?? "none")): \(pages.count) pages saved, "
            + "\(Set(sizes).count) distinct sizes, \(sizes.reduce(0, +)) bytes, at \(folder.path)"
    }
}
#endif
