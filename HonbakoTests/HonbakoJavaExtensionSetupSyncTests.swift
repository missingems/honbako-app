@testable import Honbako
import Foundation
import HonbakoKit
import Testing

@MainActor
struct HonbakoJavaExtensionSetupSyncTests {
    @MainActor private final class MemoryStore: HonbakoSourceSetupCloudStore {
        var values: [String: Data] = [:]
        var writes = 0
        var keys: [String] { Array(values.keys) }
        func data(forKey key: String) -> Data? { values[key] }
        func set(_ value: Data, forKey key: String) { values[key] = value; writes += 1 }
        func synchronize() -> Bool { true }
        func record(_ template: HonbakoSourceSetupRecord) -> HonbakoSourceSetupRecord? {
            let key = HonbakoSourceSetupPolicy.key(for: template)
            return values[key].flatMap { HonbakoSourceSetupPolicy.decode($0, key: key) }
        }
    }

    @MainActor private final class Device {
        let defaults: UserDefaults
        let removals: HonbakoSourceSetupRemovals
        var account = true
        var installed: [InstalledJavaExtension] = []
        init() {
            let name = "honbako.extension-sync.tests.\(UUID())"
            defaults = UserDefaults(suiteName: name)!
            defaults.removePersistentDomain(forName: name)
            removals = HonbakoSourceSetupRemovals(defaults: defaults)
        }
        var repositories: [JavaExtensionRepositories.Repository] { JavaExtensionRepositories.all(defaults: defaults) }
        var records: [HonbakoSourceSetupRecord] {
            JavaExtensionSetupSync.localRecords(repositories: repositories, installed: installed, hasFile: { _ in true })
        }
        func agree() { JavaExtensionPolicy.acceptTerms(defaults: defaults) }
        func add(_ repository: JavaExtensionRepositories.Repository) {
            JavaExtensionRepositories.store(repositories + [repository], defaults: defaults)
            if let record = JavaExtensionSetupSync.record(for: repository) { removals.forget(record) }
        }
        func remove(_ repository: JavaExtensionRepositories.Repository) {
            JavaExtensionRepositories.store(repositories.filter { $0 != repository }, defaults: defaults)
            if let record = JavaExtensionSetupSync.record(for: repository) { removals.note(record) }
        }
    }

    private func service(_ cloud: MemoryStore, _ device: Device) -> HonbakoSourceSetupSync {
        .init(store: cloud, enabled: { true }, accountAvailable: { device.account },
              localRecords: { device.records },
              restoreConnections: { records in
                  _ = try? JavaExtensionRepositories.adopt(records, removals: device.removals, defaults: device.defaults)
              },
              missingLibraryIDs: { [] }, removals: device.removals)
    }

    private static let repository = JavaExtensionRepositories.Repository(
        indexURL: URL(string: "https://extensions.example.com/index.min.json")!, name: "Example Extensions")
    private static let otherRepository = JavaExtensionRepositories.Repository(
        indexURL: URL(string: "https://other.example.com/repo/index.min.json")!, name: "Other Extensions")

    private static func installed(_ id: String, name: String, repository: URL? = Self.repository.indexURL, version: Int64 = 3) -> InstalledJavaExtension {
        .init(packageName: "com.example.extension.en.\(id)", name: name, versionName: "1.4.\(version)", versionCode: version,
              language: "en", isNsfw: false, iconURL: nil, repositoryURL: repository, sources: [],
              packageURL: URL(string: "https://extensions.example.com/apk/\(id).apk"), packageSHA256: String(repeating: "b", count: 64))
    }

    private static func offer(_ id: String, library: String = "1.4",
                              in repository: JavaExtensionRepositories.Repository = Self.repository) -> JavaExtensionRepositories.Offer {
        .init(package: .init(name: id, packageName: "com.example.extension.en.\(id)", extensionLib: library, versionCode: 3,
                             versionName: "1.4.3", language: "en", contentWarning: 0, iconURL: nil,
                             artifacts: [.init(format: .javaArchive, url: URL(string: "https://extensions.example.com/jar/\(id).jar")!)],
                             sources: []),
              repository: repository)
    }

    @Test("An installed extension syncs only its id, name, version and repository, never its file, address or hash")
    func extensionRecordHasNoPackage() throws {
        let record = try #require(JavaExtensionSetupSync.record(for: Self.installed("alpha", name: "Alpha")))
        #expect(record.kind == .javaExtension)
        #expect(record.id == "com.example.extension.en.alpha")
        #expect(record.repositoryURL == Self.repository.indexURL.absoluteString)
        #expect(record.version == 3)
        #expect(record.packageURL == nil && record.packageSHA256 == nil && record.serverURL == nil)
        let data = try #require(HonbakoSourceSetupPolicy.encode(record))
        let text = try #require(String(data: data, encoding: .utf8))
        for forbidden in ["apk", "jar", "bbbb", "terms", "showAdult", "password", "cookie"] { #expect(!text.contains(forbidden)) }
        #expect(HonbakoSourceSetupPolicy.key(for: record).contains(".extension."))
        let repository = try #require(JavaExtensionSetupSync.record(for: Self.repository))
        #expect(HonbakoSourceSetupPolicy.key(for: repository).contains(".repository."))
    }

    @Test("Records that can't be synced safely are left out instead of failing")
    func unsafeRecordsSkipped() {
        #expect(JavaExtensionSetupSync.record(for: Self.installed("alpha", name: "Alpha", repository: nil)) == nil)
        #expect(JavaExtensionSetupSync.record(for: Self.installed("alpha", name: "Alpha", repository: URL(string: "http://extensions.example.com/index.min.json"))) == nil)
        #expect(JavaExtensionSetupSync.record(for: .init(indexURL: URL(string: "https://extensions.example.com/index.min.json?token=secret")!, name: "Query")) == nil)
        #expect(JavaExtensionSetupSync.record(for: .init(indexURL: URL(string: "http://extensions.example.com/index.min.json")!, name: "Plain")) == nil)
        #expect(JavaExtensionSetupSync.record(for: Self.installed("alpha", name: "Alpha", version: 9_000_000_000))?.version == nil)
        var withPackage = HonbakoSourceSetupRecord(id: "com.example.extension.en.alpha", kind: .javaExtension, name: "Alpha",
                                                   repositoryURL: "https://extensions.example.com/index.min.json")
        #expect(HonbakoSourceSetupPolicy.validate(withPackage))
        withPackage.packageURL = "https://extensions.example.com/apk/alpha.apk"
        #expect(!HonbakoSourceSetupPolicy.validate(withPackage))
        #expect(!HonbakoSourceSetupPolicy.validate(.init(id: "com.example.extension.en.alpha", kind: .javaExtension, name: "Alpha")))
        #expect(!HonbakoSourceSetupPolicy.validate(.init(id: "komga.home", kind: .javaExtension, name: "Alpha", repositoryURL: "https://extensions.example.com/index.min.json")))
    }

    @Test("An extension without its file here isn't counted as installed")
    func localRecordsNeedFile() {
        let installed = [Self.installed("alpha", name: "Alpha"), Self.installed("beta", name: "Beta")]
        let device = JavaExtensionSetupSync.localRecords(repositories: [Self.repository], installed: installed,
                                                         hasFile: { $0.hasSuffix("alpha") })
        #expect(device.map(\.id) == [Self.repository.indexURL.absoluteString, "com.example.extension.en.alpha"])
    }

    @Test("Repositories merge across devices, and a new device lists the extensions it doesn't have")
    func repositoriesUnion() async throws {
        let cloud = MemoryStore(), first = Device(), second = Device()
        first.agree(); second.agree()
        first.add(Self.repository)
        first.installed = [Self.installed("alpha", name: "Alpha"), Self.installed("beta", name: "Beta")]
        second.add(Self.otherRepository)
        let firstSync = service(cloud, first), secondSync = service(cloud, second)
        await firstSync.refresh()
        #expect(cloud.writes == 3)
        await secondSync.refresh()
        #expect(Set(second.repositories) == [Self.repository, Self.otherRepository])
        #expect(secondSync.missingRepositories.isEmpty)
        #expect(secondSync.missingExtensions.map(\.name) == ["Alpha", "Beta"])
        await firstSync.refresh()
        #expect(Set(first.repositories) == [Self.repository, Self.otherRepository])
        #expect(firstSync.missing.isEmpty && secondSync.missing.isEmpty)
        #expect(secondSync.backupCount == 0)
        #expect(second.installed.isEmpty)
        let settled = cloud.writes
        for _ in 0..<3 { await firstSync.refresh(); await secondSync.refresh() }
        #expect(cloud.writes == settled)
    }

    @Test("A device that hasn't agreed to the terms adds no repository until it does")
    func termsGateAdoption() async throws {
        let cloud = MemoryStore(), first = Device(), second = Device()
        first.agree(); first.add(Self.repository)
        await service(cloud, first).refresh()
        let secondSync = service(cloud, second)
        await secondSync.refresh()
        #expect(second.repositories.isEmpty)
        #expect(secondSync.missingRepositories.map(\.name) == ["Example Extensions"])
        #expect(throws: (any Error).self) { try JavaExtensionRepositories.adopt(secondSync.missingRepositories, defaults: second.defaults) }
        #expect(second.repositories.isEmpty)
        second.agree()
        await secondSync.refresh()
        #expect(second.repositories == [Self.repository])
        #expect(secondSync.missingRepositories.isEmpty)
    }

    @Test("Adopting adds only https repositories not already here, and never one removed here")
    func adoptFilters() throws {
        let device = Device(); device.agree()
        device.add(Self.repository)
        var removed = try #require(JavaExtensionSetupSync.record(for: Self.otherRepository)); removed.removed = true
        let third = JavaExtensionRepositories.Repository(indexURL: URL(string: "https://third.example.com/index.min.json")!, name: "Third")
        let thirdRecord = try #require(JavaExtensionSetupSync.record(for: third))
        device.removals.note(thirdRecord)
        let added = try JavaExtensionRepositories.adopt([try #require(JavaExtensionSetupSync.record(for: Self.repository)), removed, thirdRecord],
                                                        removals: device.removals, defaults: device.defaults)
        #expect(added.isEmpty)
        #expect(device.repositories == [Self.repository])
        device.removals.forget(thirdRecord)
        #expect(try JavaExtensionRepositories.adopt([thirdRecord], removals: device.removals, defaults: device.defaults) == [third])
    }

    @Test("Removing a repository stops it reaching other devices, even when iCloud was out of reach at the time")
    func removalTombstone() async throws {
        let cloud = MemoryStore(), first = Device(), second = Device(), third = Device()
        for device in [first, second, third] { device.agree() }
        first.add(Self.repository)
        let firstSync = service(cloud, first), secondSync = service(cloud, second)
        await firstSync.refresh()
        await secondSync.refresh()
        #expect(second.repositories == [Self.repository])

        first.account = false
        first.remove(Self.repository)
        await firstSync.refresh()
        first.account = true
        await firstSync.refresh()
        #expect(first.repositories.isEmpty)
        #expect(first.removals.keys.isEmpty)
        let template = try #require(JavaExtensionSetupSync.record(for: Self.repository))
        #expect(cloud.record(template)?.removed == true)

        await secondSync.refresh()
        #expect(second.repositories == [Self.repository])
        #expect(cloud.record(template)?.removed == true)
        let thirdSync = service(cloud, third)
        await thirdSync.refresh()
        #expect(third.repositories.isEmpty)
        #expect(thirdSync.missingRepositories.isEmpty)

        first.add(Self.repository)
        await firstSync.refresh()
        #expect(cloud.record(template)?.removed == false)
        await thirdSync.refresh()
        #expect(third.repositories == [Self.repository])
    }

    @Test("Installing what another device has waits for this device's own terms and fetches nothing before")
    func installNeedsTerms() async throws {
        let device = Device()
        let missing = [try #require(JavaExtensionSetupSync.record(for: Self.installed("alpha", name: "Alpha")))]
        var fetched = 0
        await #expect(throws: (any Error).self) {
            _ = try await JavaExtensionSetupSync.install(missing, repositories: [Self.repository], defaults: device.defaults,
                offers: { _ in fetched += 1; return [] }, install: { _ in Issue.record("installed without terms") })
        }
        #expect(fetched == 0)
    }

    @Test("Only extensions from repositories on this device install, each through the normal install path")
    func installFromSyncedRepositories() async throws {
        let device = Device(); device.agree()
        let missing = try [
            Self.installed("alpha", name: "Alpha"), Self.installed("beta", name: "Beta"),
            Self.installed("gone", name: "Gone"), Self.installed("old", name: "Old"),
            Self.installed("elsewhere", name: "Elsewhere", repository: Self.otherRepository.indexURL),
        ].map { try #require(JavaExtensionSetupSync.record(for: $0)) }
        #expect(JavaExtensionSetupSync.installable(missing, repositoryURLs: [Self.repository.indexURL.absoluteString]).count == 4)
        var fetches: [URL] = [], installs: [String] = []
        let outcome = try await JavaExtensionSetupSync.install(missing, repositories: [Self.repository], defaults: device.defaults,
            offers: { repository in
                fetches.append(repository.indexURL)
                return [Self.offer("alpha"), Self.offer("beta"), Self.offer("old", library: "1.2")]
            },
            install: { offer in
                if offer.id.hasSuffix("beta") { throw SourceError.message("Refused") }
                installs.append(offer.id)
            })
        #expect(fetches == [Self.repository.indexURL])
        #expect(installs == ["com.example.extension.en.alpha"])
        #expect(outcome.installed == installs)
        #expect(Set(outcome.failed.map(\.name)) == ["Beta", "Gone", "Old"])
        #expect(outcome.failed.first { $0.name == "Gone" }?.message == JavaExtensionSetupSync.notInRepositoryMessage)
    }
}
