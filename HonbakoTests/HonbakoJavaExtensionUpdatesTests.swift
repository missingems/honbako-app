@testable import Honbako
import Foundation
import Testing
import UserNotifications

@MainActor
struct HonbakoJavaExtensionUpdatesTests {
    nonisolated private static let home = JavaExtensionRepositories.Repository(
        indexURL: URL(string: "https://extensions.example.com/index.min.json")!, name: "Example Extensions")
    nonisolated private static let other = JavaExtensionRepositories.Repository(
        indexURL: URL(string: "https://other.example.com/index.min.json")!, name: "Other Extensions")

    nonisolated private static func installed(_ id: String, _ version: Int64, from repository: URL? = home.indexURL, adult: Bool = false) -> InstalledJavaExtension {
        .init(packageName: "com.example.\(id)", name: id, versionName: "1.4.\(version)", versionCode: version, language: "en",
              isNsfw: adult, iconURL: nil, repositoryURL: repository, sources: [])
    }

    nonisolated private static func offer(_ id: String, _ version: Int64, in repository: JavaExtensionRepositories.Repository = home,
                              library: String = "1.4", warning: Int64 = 0) -> JavaExtensionRepositories.Offer {
        .init(package: .init(name: id, packageName: "com.example.\(id)", extensionLib: library, versionCode: version,
                             versionName: "1.4.\(version)", language: "en", contentWarning: warning, iconURL: nil, artifacts: [], sources: []),
              repository: repository)
    }

    private static func store() -> (JavaExtensionUpdates, UserDefaults) {
        let defaults = UserDefaults(suiteName: "HonbakoJavaExtensionUpdatesTests.\(UUID().uuidString)")!
        return (JavaExtensionUpdates(defaults: defaults), defaults)
    }

    @Test("Only a newer version that can run, from the extension's own repository, is an update")
    func newer() {
        let installed = [Self.installed("alpha", 3), Self.installed("beta", 3), Self.installed("gamma", 3), Self.installed("delta", 3),
                         Self.installed("epsilon", 3), Self.installed("zeta", 3, from: nil)]
        let offers = [Self.offer("alpha", 5), Self.offer("alpha", 4), Self.offer("beta", 3), Self.offer("gamma", 9, in: Self.other),
                      Self.offer("delta", 4, library: "2.0"), Self.offer("epsilon", 4, warning: 3), Self.offer("zeta", 4), Self.offer("new", 1)]
        let found = JavaExtensionUpdates.newer(in: offers, installed: installed, showsAdult: false)
        #expect(found.map(\.mark) == ["com.example.alpha@5"])
        #expect(found.first?.installedVersion == "1.4.3" && found.first?.versionName == "1.4.5")
        #expect(JavaExtensionUpdates.newer(in: offers, installed: installed, showsAdult: true).map(\.name) == ["alpha", "epsilon"])
    }

    @Test("Asks only the repositories in use, and one that doesn't answer takes nothing back")
    func check() async {
        let (updates, defaults) = Self.store()
        let installed = [Self.installed("alpha", 3)]
        #expect(updates.isDue(after: 60))
        await updates.check(installed: installed, repositories: [Self.home, Self.other]) { repository in
            #expect(repository == Self.home)
            return [Self.offer("alpha", 4)]
        }
        #expect(updates.updates.map(\.name) == ["alpha"])
        #expect(!updates.isDue(after: 60) && updates.isDue(after: 60, now: .now.addingTimeInterval(61)))

        await updates.check(installed: installed, repositories: [Self.home]) { _ in throw URLError(.notConnectedToInternet) }
        #expect(updates.updates.map(\.name) == ["alpha"])
        #expect(JavaExtensionUpdates(defaults: defaults).updates == updates.updates, "kept until the next launch")

        updates.settle(installed: installed)
        #expect(updates.updates.count == 1)
        updates.settle(installed: [Self.installed("alpha", 4)])
        #expect(updates.updates.isEmpty)
    }

    @Test("An update goes when its 18+ extension is turned off, and a blocked extension has none")
    func turnedOff() async {
        let (updates, defaults) = Self.store()
        defaults.set(true, forKey: JavaExtensionPolicy.showsAdultKey)
        let adult = Self.installed("alpha", 3, adult: true)
        await updates.check(installed: [adult], repositories: [Self.home]) { _ in [Self.offer("alpha", 4, warning: 2)] }
        updates.settle(installed: [adult])
        #expect(updates.updates.count == 1)
        defaults.set(false, forKey: JavaExtensionPolicy.showsAdultKey)
        updates.settle(installed: [adult])
        #expect(updates.updates.isEmpty)

        let blocks = JavaExtensionConfig(blocklist: .init(packages: ["com.example.alpha"]))
        #expect(JavaExtensionUpdates.newer(in: [Self.offer("alpha", 4)], installed: [Self.installed("alpha", 3)],
                                           showsAdult: true, config: blocks).isEmpty)
    }

    @Test("A repository that went back to an older version replaces nothing")
    func rolledBack() async {
        let (updates, _) = Self.store()
        let installed = [Self.installed("alpha", 3)]
        await updates.check(installed: installed, repositories: [Self.home]) { _ in [Self.offer("alpha", 5)] }
        let installer = JavaExtensionUpdates.Installer(repositories: { [Self.home] }, offers: { _ in [Self.offer("alpha", 2)] },
                                                       install: { _ in Issue.record("An older version was installed") },
                                                       installed: { installed }, refreshSources: {})
        #expect(await updates.install(updates.updates, with: installer).count == 1)
    }

    @Test("Offline, the next look isn't put off a day")
    func offline() async {
        let (updates, _) = Self.store()
        await updates.check(installed: [Self.installed("alpha", 3)], repositories: [Self.home]) { _ in throw URLError(.timedOut) }
        #expect(updates.isDue(after: JavaExtensionUpdates.interval))
    }

    @Test("Update All asks each repository once, goes on past a failure, and leaves only what failed")
    func updateAll() async {
        let (updates, _) = Self.store()
        var installed = [Self.installed("alpha", 3), Self.installed("beta", 3), Self.installed("gamma", 3)]
        await updates.check(installed: installed, repositories: [Self.home]) { _ in
            [Self.offer("alpha", 4), Self.offer("beta", 4), Self.offer("gamma", 4)]
        }
        #expect(updates.updates.count == 3)

        let asked = Counter()
        var refreshes = 0
        let installer = JavaExtensionUpdates.Installer(repositories: { [Self.home] }, offers: { _ in
            await asked.add()
            return [Self.offer("alpha", 4), Self.offer("alpha", 5), Self.offer("beta", 4), Self.offer("gamma", 4)]
        }, install: { offer in
            #expect(updates.working.contains(offer.id))
            if offer.id == "com.example.beta" { throw URLError(.timedOut) }
            installed.removeAll { $0.packageName == offer.id }
            installed.append(Self.installed(offer.package.name, offer.package.versionCode))
        }, installed: { installed }, refreshSources: { refreshes += 1 })

        let failures = await updates.install(updates.updates, with: installer)
        #expect(failures.map(\.name) == ["beta"])
        #expect(updates.updates.map(\.name) == ["beta"])
        #expect(installed.first { $0.name == "alpha" }?.versionCode == 5)
        #expect(await asked.count == 1 && refreshes == 1 && updates.working.isEmpty)

        let alone = JavaExtensionUpdates.Installer(repositories: { [] }, installed: { installed }, refreshSources: { refreshes += 1 })
        #expect(await updates.install(updates.updates, with: alone).count == 1)
        #expect(updates.updates.count == 1 && refreshes == 1)
    }

    private actor Counter {
        private(set) var count = 0
        func add() { count += 1 }
    }

    @Test("Each version is told once: a badge until it is looked at, and one reminder")
    func toldOnce() async throws {
        let (updates, _) = Self.store()
        let installed = [Self.installed("alpha", 3), Self.installed("beta", 3)]
        #expect(!updates.hasUnseen && updates.reminder() == nil)
        await updates.check(installed: installed, repositories: [Self.home]) { _ in [Self.offer("alpha", 4)] }
        #expect(updates.hasUnseen)
        updates.markSeen()
        #expect(!updates.hasUnseen)

        let reminder = try #require(updates.reminder())
        #expect(reminder.content.body == "alpha")
        #expect(NotificationManager.destination(category: reminder.content.categoryIdentifier, userInfo: [:]) == NotificationManager.notificationsURL)
        updates.didRemind()
        #expect(updates.reminder() == nil)

        await updates.check(installed: installed, repositories: [Self.home]) { _ in [Self.offer("alpha", 4), Self.offer("beta", 4)] }
        #expect(updates.hasUnseen && updates.reminder() != nil)
        updates.wantsReminders = false
        #expect(updates.reminder() == nil)
    }
}
