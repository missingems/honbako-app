import CoreData
import Foundation

actor LibraryCopies {
    static let shared = LibraryCopies(folder: .documentsDirectory.appending(path: "Backups", directoryHint: .isDirectory))

    enum Outcome: Equatable {
        case putBack(missingSources: [String])
        case failed
    }

    private static let day: TimeInterval = 86_400
    private static let copiesKept = 4

    private let folder: URL
    private let defaults: UserDefaults
    private var isBusy = false

    init(folder: URL, defaults: UserDefaults = .standard) { (self.folder, self.defaults) = (folder, defaults) }

    private static let work = BackgroundTurn("backup", needsNetwork: false)

    nonisolated func register() { Self.work.register { await self.keepUp() } }

    func keepUp(now: Date = Date()) async {
        guard defaults.object(forKey: "AutomaticBackups.enabled") as? Bool ?? true else { return }
        let last = Date(timeIntervalSince1970: defaults.double(forKey: "AutomaticBackups.lastBackup"))
        var due = last.addingTimeInterval(Self.day)
        if due <= now {
            if !isBusy {
                isBusy = true
                if await makeCopy(now: now) {
                    defaults.set(now.timeIntervalSince1970, forKey: "AutomaticBackups.lastBackup")
                    clearOut()
                }
                isBusy = false
            }
            due = now.addingTimeInterval(Self.day)
        }
        await Self.work.ask(after: due)
    }

    private func makeCopy(now: Date) async -> Bool {
        do {
            let parts = LibraryCopy.Part.allCases.filter { $0 != .news }
            var copy = try await LibraryDatabase.shared.container.offMain { context in
                Result {
                    var copy = LibraryCopy(made: now)
                    copy.rows = try LibraryCopy.rows(of: parts, in: context)
                    return copy
                }
            }.get()
            copy.isAutomatic = true
            copy.settings = CopiedSettings.taken(from: defaults, sources: (copy.rows[.sources] ?? []).compactMap { $0["id"] as? String })
            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try copy.file().write(to: folder.appending(path: Self.fileName(now)), options: .atomic)
            return true
        } catch {
            AppLog.problem("A copy of the library couldn’t be made: \(error)")
            return false
        }
    }

    static func fileName(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "honbako_" + format.string(from: date) + ".aib"
    }

    func clearOut() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let automatic = files.compactMap { file in
            autoreleasepool { LibraryCopy(contentsOf: file).flatMap { $0.isAutomatic ? (file, $0.made) : nil } }
        }
        for (file, _) in automatic.sorted(by: { $0.1 > $1.1 }).dropFirst(Self.copiesKept) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    nonisolated func open(_ address: URL) -> LibraryCopy? {
        let isBorrowed = address.startAccessingSecurityScopedResource()
        defer { if isBorrowed { address.stopAccessingSecurityScopedResource() } }
        return LibraryCopy(contentsOf: address)
    }

    func putBack(_ copy: LibraryCopy) async -> Outcome {
        guard !isBusy else { return .failed }
        isBusy = true
        defer { isBusy = false }
        guard await makeCopy(now: Date()) else { return .failed }
        let result = await LibraryDatabase.shared.seriesWrites.perform { context in Result { try LibraryReturn.run(copy, in: context) } }
        if case .failure(let error) = result {
            AppLog.problem("A copy of the library couldn’t be put back: \(error)")
            return .failed
        }
        let copied = copy.rows[.sources] ?? []
        let setUp = Set(copied.filter { $0["config"] != nil }.compactMap { $0["id"] as? String })
        if !setUp.isEmpty { await SourceList.shared.reopen() }
        let loaded = Set(await SourceList.shared.entries(withExtensions: false).map(\.key))
        if let settings = copy.settings {
            await CopiedSettings.put(settings, sources: loaded.union(setUp), into: defaults)
        }
        await MainActor.run {
            for news: Notification.Name in [.readingChanged, .tagsChanged, .shelfChanged] {
                NotificationCenter.default.post(name: news, object: nil)
            }
        }
        return .putBack(missingSources: Set(copied.compactMap { $0["id"] as? String }).subtracting(loaded).sorted())
    }
}
