import Foundation

final class HonbakoLastShelf: @unchecked Sendable {
    static let shared = HonbakoLastShelf()

    private struct Kept: Codable {
        let edition: String
        let saved: [HonbakoBook]
        let userTags: [String]
    }

    private let file: URL
    private let edition: String
    private let lock = NSLock()
    private var changes = 0
    private var mayBeOnDisk = true
    private var savedAt: Int?

    init(file: URL = URL.cachesDirectory.appendingPathComponent("HonbakoLastShelf.json"),
         edition: String = HonbakoLastShelf.currentEdition) {
        self.file = file
        self.edition = edition
    }

    static var currentEdition: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return "\(build)|\(Bundle.main.preferredLocalizations.first ?? "")|\(Locale.current.identifier)"
    }

    var changeCount: Int { lock.withLock { changes } }

    var isCurrent: Bool { lock.withLock { savedAt == changes } }

    func libraryChanged() {
        lock.withLock {
            changes += 1
            savedAt = nil
            removeFile()
        }
    }

    func forgetLastLaunch() {
        lock.withLock { if savedAt == nil { removeFile() } }
    }

    private func removeFile() {
        guard mayBeOnDisk else { return }
        mayBeOnDisk = false
        try? FileManager.default.removeItem(at: file)
    }

    func save(_ library: HonbakoLibrarySnapshot, readAt count: Int) {
        guard lock.withLock({ changes == count && savedAt != count }) else { return }
        let draft = file.appendingPathExtension(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: draft) }
        do {
            let saved = try HonbakoShelfAddresses.hidingKeys(in: library.saved)
            try JSONEncoder().encode(Kept(edition: edition, saved: saved, userTags: library.userTags))
                .write(to: draft, options: .completeFileProtectionUntilFirstUserAuthentication)
        } catch is HonbakoShelfAddresses.PrivateAddress {
            return lock.withLock {
                guard changes == count else { return }
                removeFile()
                savedAt = count
            }
        } catch {
            return AppLog.problem("The shelf could not be kept for the next launch: \(error)")
        }
        lock.withLock {
            guard changes == count, rename(draft.path, file.path) == 0 else { return }
            mayBeOnDisk = true
            savedAt = count
        }
    }

    func load() -> HonbakoLibrarySnapshot? {
        guard let data = try? Data(contentsOf: file),
              let kept = try? JSONDecoder().decode(Kept.self, from: data), kept.edition == edition,
              let saved = try? HonbakoShelfAddresses.puttingKeysBack(in: kept.saved) else { return nil }
        return HonbakoLibrarySnapshot(saved: saved, recent: [], userTags: kept.userTags)
    }
}
