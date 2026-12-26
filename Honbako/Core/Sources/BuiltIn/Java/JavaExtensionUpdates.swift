#if HONBAKO_APP
import HonbakoKit
import UIKit
import UserNotifications

@MainActor
final class JavaExtensionUpdates: ObservableObject {
    struct Update: Codable, Equatable, Identifiable, Sendable {
        let packageName: String
        let name: String
        let iconURL: URL?
        let installedVersion: String
        let versionName: String
        let versionCode: Int64
        let repositoryURL: URL

        var id: String { packageName }
        var mark: String { "\(packageName)@\(versionCode)" }
    }

    typealias Offers = @Sendable (JavaExtensionRepositories.Repository) async throws -> [JavaExtensionRepositories.Offer]

    struct Installer {
        var repositories: @MainActor () -> [JavaExtensionRepositories.Repository] = { JavaExtensionRepositories.all() }
        var offers: Offers = { try await JavaExtensionRepositories.offers(in: $0) }
        var install: @MainActor (JavaExtensionRepositories.Offer) async throws -> Void = { _ = try await JavaExtensionRepositories.install($0) }
        var installed: @MainActor () -> [InstalledJavaExtension] = { JavaExtensionLibrary.installed() }
        var refreshSources: @MainActor () async -> Void = { await SourceList.shared.extensionsChanged() }
    }

    static let shared = JavaExtensionUpdates()
    nonisolated static let notificationCategory = "extensionUpdates"
    static let interval: TimeInterval = 20 * 60 * 60
    nonisolated private static let job = BackgroundTurn("extensionUpdates", needsNetwork: true)

    private enum Key {
        static let updates = "Honbako.Extensions.updates"
        static let checkedAt = "Honbako.Extensions.updatesCheckedAt"
        static let seen = "Honbako.Extensions.updatesSeen"
        static let reminded = "Honbako.Extensions.updatesReminded"
        static let reminds = "Honbako.Extensions.updateReminders"
    }

    @Published private(set) var updates: [Update]
    @Published private(set) var working: Set<String> = []
    @Published private var seen: Set<String>
    private let defaults: UserDefaults
    private var checking: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        updates = defaults.data(forKey: Key.updates).flatMap { try? JSONDecoder().decode([Update].self, from: $0) } ?? []
        seen = Set(defaults.stringArray(forKey: Key.seen) ?? [])
    }

    nonisolated static func newer(
        in offers: [JavaExtensionRepositories.Offer], installed: [InstalledJavaExtension], showsAdult: Bool,
        config: JavaExtensionConfig = JavaExtensionConfigStore.shared.current
    ) -> [Update] {
        let installed = Dictionary(installed.map { ($0.packageName, $0) }, uniquingKeysWith: { first, _ in first })
        var found: [String: Update] = [:]
        for offer in offers {
            let package = offer.package
            guard let current = installed[package.packageName], current.repositoryURL == offer.repository.indexURL,
                  package.versionCode > max(current.versionCode, found[package.packageName]?.versionCode ?? 0),
                  offer.isSupported, showsAdult || !offer.isAdult,
                  !config.blocksPackage(name: package.packageName, address: nil) else { continue }
            found[package.packageName] = .init(packageName: package.packageName, name: package.name, iconURL: package.iconURL,
                                               installedVersion: current.versionName, versionName: package.versionName,
                                               versionCode: package.versionCode, repositoryURL: offer.repository.indexURL)
        }
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func check(olderThan age: TimeInterval = interval) async {
        if let checking { return await checking.value }
        guard JavaExtensionRuntime.isAvailable, isDue(after: age) else { return }
        let task = Task {
            await check(installed: JavaExtensionLibrary.installed(), repositories: JavaExtensionRepositories.all(),
                        offers: { try await JavaExtensionRepositories.offers(in: $0) })
            settle()
        }
        checking = task
        await task.value
        checking = nil
    }

    func isDue(after age: TimeInterval, now: Date = .now) -> Bool {
        guard let last = defaults.object(forKey: Key.checkedAt) as? Date, last <= now else { return true }
        return now.timeIntervalSince(last) >= age
    }

    func check(installed: [InstalledJavaExtension], repositories: [JavaExtensionRepositories.Repository],
               now: Date = .now, offers: Offers) async {
        let used = Set(installed.compactMap(\.repositoryURL))
        let showsAdult = JavaExtensionPolicy.showsAdult(defaults: defaults)
        var found: [Update] = []
        var answered = used.isEmpty
        for repository in repositories where used.contains(repository.indexURL) {
            do {
                found += Self.newer(in: try await offers(repository), installed: installed, showsAdult: showsAdult)
                answered = true
            } catch {
                found += updates.filter { $0.repositoryURL == repository.indexURL }
            }
        }
        guard !Task.isCancelled else { return }
        store(found)
        if answered { defaults.set(now, forKey: Key.checkedAt) }
    }

    func settle(installed: [InstalledJavaExtension] = JavaExtensionLibrary.installed()) {
        let showsAdult = JavaExtensionPolicy.showsAdult(defaults: defaults)
        let left = updates.filter { update in
            guard let current = installed.first(where: { $0.packageName == update.packageName }) else { return false }
            return current.versionCode < update.versionCode && (showsAdult || !current.isNsfw)
        }
        if left != updates { store(left) }
    }

    private func store(_ found: [Update]) {
        updates = found
        defaults.set(try? JSONEncoder().encode(found), forKey: Key.updates)
    }

    func install(_ wanted: [Update], with installer: Installer = Installer()) async -> [(name: String, message: String)] {
        let wanted = wanted.filter { !working.contains($0.packageName) }
        working.formUnion(wanted.map(\.packageName))
        defer { working.subtract(wanted.map(\.packageName)) }
        var failures: [(name: String, message: String)] = []
        var lists: [URL: [JavaExtensionRepositories.Offer]] = [:]
        var changed = false
        for update in wanted {
            do {
                guard let repository = installer.repositories().first(where: { $0.indexURL == update.repositoryURL }) else {
                    throw SourceError.message(String(localized: "Its repository isn’t on this device."))
                }
                if lists[repository.indexURL] == nil { lists[repository.indexURL] = try await installer.offers(repository) }
                guard let offer = lists[repository.indexURL]?.filter({ $0.id == update.packageName && $0.package.versionCode >= update.versionCode })
                    .max(by: { $0.package.versionCode < $1.package.versionCode }) else {
                    throw SourceError.message(String(localized: "The extension couldn’t be downloaded."))
                }
                try await installer.install(offer)
                changed = true
            } catch {
                failures.append((update.name, error.honbakoDescription()))
            }
            working.remove(update.packageName)
            settle(installed: installer.installed())
        }
        if changed { await installer.refreshSources() }
        return failures
    }

    var hasUnseen: Bool { updates.contains { !seen.contains($0.mark) } }

    func markSeen() {
        guard hasUnseen else { return }
        seen = Set(updates.map(\.mark))
        defaults.set(seen.sorted(), forKey: Key.seen)
    }

    var wantsReminders: Bool {
        get { defaults.object(forKey: Key.reminds) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.reminds) }
    }

    func reminder() -> UNNotificationRequest? {
        let told = Set(defaults.stringArray(forKey: Key.reminded) ?? [])
        guard wantsReminders, updates.contains(where: { !told.contains($0.mark) }) else { return nil }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Extension Updates")
        content.body = Self.summary(of: updates)
        content.sound = .default
        content.categoryIdentifier = Self.notificationCategory
        return .init(identifier: Self.notificationCategory, content: content, trigger: nil)
    }

    func didRemind() { defaults.set(updates.map(\.mark).sorted(), forKey: Key.reminded) }

    nonisolated static func summary(of updates: [Update]) -> String {
        updates.count > 3 ? String(localized: "\(updates.count) extensions can be updated.") : updates.map(\.name).formatted(.list(type: .and))
    }

    private func remind() async {
        guard !Task.isCancelled, let request = reminder(),
              UIApplication.shared.applicationState != .active,
              await NotificationManager.shared.isAuthorized() else { return }
        do {
            try await UNUserNotificationCenter.current().add(request)
            didRemind()
        } catch { AppLog.problem("Sending the extension reminder failed: \(error)") }
    }

    nonisolated static func register() {
        job.register {
            await shared.schedule()
            await shared.check()
            await shared.remind()
            await shared.schedule()
        }
    }

    func start() {
        guard observers.isEmpty else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(HonbakoExtensionsHelp.Runtime.fixtureArgument) { return updates = Self.samples }
        #endif
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in await JavaExtensionUpdates.shared.look() }
            },
            center.addObserver(forName: JavaExtensionRepositories.setupChanged, object: nil, queue: .main) { _ in
                Task { @MainActor in JavaExtensionUpdates.shared.settle() }
            }
        ]
        Task { await look() }
    }

    private func look() async {
        settle()
        await check()
        await schedule()
    }

    func schedule() async {
        guard JavaExtensionRuntime.isAvailable, wantsReminders, !JavaExtensionLibrary.installed().isEmpty,
              await NotificationManager.shared.isAuthorized() else { return Self.job.cancel() }
        let last = defaults.object(forKey: Key.checkedAt) as? Date ?? .now
        await Self.job.ask(after: max(last.addingTimeInterval(Self.interval), .now.addingTimeInterval(60 * 60)))
    }

    #if DEBUG
    private static let samples = ["Example Comics", "Paper Lantern", "Quiet Harbor"].enumerated().map { index, name in
        Update(packageName: "com.example.\(index)", name: name, iconURL: nil, installedVersion: "1.4.\(index + 1)",
               versionName: "1.4.\(index + 4)", versionCode: 9, repositoryURL: URL(string: "https://extensions.example.com/index.min.json")!)
    }
    #endif
}
#endif
