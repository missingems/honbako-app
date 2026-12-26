import CloudKit
import Foundation
import Observation
import UIKit

@MainActor @Observable
final class HonbakoSourceSetupSync {
    static let shared: HonbakoSourceSetupSync = {
        let process = ProcessInfo.processInfo
        #if DEBUG
        if process.arguments.contains(fixtureArgument) { return fixture() }
        #endif
        let allowed = HonbakoSourceSetupPolicy.permitsLiveStore(arguments: process.arguments, environment: process.environment)
        return HonbakoSourceSetupSync(store: allowed ? HonbakoUbiquitousSourceSetupStore() : nil,
            enabled: { LibraryDatabase.cloudContainer != nil && LibraryDatabase.shared.isMirrored && Choices.syncsWithICloud.value },
            accountAvailable: {
                guard let id = LibraryDatabase.cloudContainer else { return false }
                return (try? await CKContainer(identifier: id).accountStatus()) == .available
            },
            localRecords: { await SourceList.shared.setupRecords() },
            restoreConnections: { await SourceList.shared.adopt($0) },
            missingLibraryIDs: { await SourceList.shared.missingFromLibrary() },
            removals: .standard)
    }()

    private(set) var missing: [HonbakoSourceSetupRecovery] = []
    private(set) var personalServers: [HonbakoSourceSetupRecord] = []
    private(set) var missingRepositories: [HonbakoSourceSetupRecord] = []
    private(set) var missingExtensions: [HonbakoSourceSetupRecord] = []
    private(set) var isFixture = false
    private(set) var isChecking = false
    private(set) var lastError: String?
    private(set) var backupCount = 0
    private(set) var cloudAvailable = false

    @ObservationIgnored private let store: (any HonbakoSourceSetupCloudStore)?
    @ObservationIgnored private let enabled: () -> Bool
    @ObservationIgnored private let accountAvailable: () async -> Bool
    @ObservationIgnored private let localRecords: () async -> [HonbakoSourceSetupRecord]
    @ObservationIgnored private let restoreConnections: ([HonbakoSourceSetupRecord]) async -> Void
    @ObservationIgnored private let missingLibraryIDs: () async -> [String]
    @ObservationIgnored private let removals: HonbakoSourceSetupRemovals?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var localSnapshot: [String: HonbakoSourceSetupRecord]?
    @ObservationIgnored private var retryKeys: Set<String> = []
    @ObservationIgnored private var started = false
    @ObservationIgnored private var refreshPending = false

    init(store: (any HonbakoSourceSetupCloudStore)?, enabled: @escaping () -> Bool,
         accountAvailable: @escaping () async -> Bool,
         localRecords: @escaping () async -> [HonbakoSourceSetupRecord],
         restoreConnections: @escaping ([HonbakoSourceSetupRecord]) async -> Void,
         missingLibraryIDs: @escaping () async -> [String],
         removals: HonbakoSourceSetupRemovals? = nil) {
        self.store = store; self.enabled = enabled; self.accountAvailable = accountAvailable
        self.localRecords = localRecords; self.restoreConnections = restoreConnections
        self.missingLibraryIDs = missingLibraryIDs; self.removals = removals
    }

    func start() {
        guard !started, store != nil else { return }
        started = true
        let names: [Notification.Name] = [.sourceArrived, .sourceLeft, .sourcesChanged,
            .shelfChanged, .init("Honbako.SourceSetup.Changed"), .init(Choices.syncsWithICloud.key),
            .CKAccountChanged, UIApplication.didBecomeActiveNotification,
            NSUbiquitousKeyValueStore.didChangeExternallyNotification, .init("Honbako.SourceSetup.Removed")]
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let sourceID = note.userInfo?["sourceID"] as? String
                let repositoryURL = note.userInfo?["repositoryURL"] as? String
                let quota = (note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int) == NSUbiquitousKeyValueStoreQuotaViolationChange
                Task { @MainActor in
                    guard let self else { return }
                    if let id = sourceID ?? repositoryURL {
                        await self.recordRemoval(id: id, repository: repositoryURL != nil)
                        return
                    }
                    if quota { self.lastError = String(localized: "iCloud has no room for additional connection details."); return }
                    await self.refresh()
                }
            })
        }
        Task { await refresh() }
    }

    func refresh() async {
        guard let store else { return }
        guard !isChecking else { refreshPending = true; return }
        isChecking = true
        defer {
            isChecking = false
            if refreshPending { refreshPending = false; Task { await refresh() } }
        }
        guard enabled() else {
            cloudAvailable = false; localSnapshot = nil; missing = []; personalServers = []
            missingRepositories = []; missingExtensions = []
            return
        }
        let missingIDs = await missingLibraryIDs()
        guard await accountAvailable(), enabled() else {
            cloudAvailable = false
            missing = missingIDs.map { .init(id: $0, record: nil) }
            missingRepositories = []; missingExtensions = []
            return
        }
        cloudAvailable = true
        store.synchronize()
        var cloud = cloudRecords(store)
        if let removals {
            var settled: Set<String> = []
            for key in removals.keys {
                if var record = cloud[key], !record.removed {
                    record.removed = true
                    guard write(record, key: key, store: store, cloud: &cloud) else { continue }
                }
                settled.insert(key)
                localSnapshot?.removeValue(forKey: key)
            }
            if !settled.isEmpty { removals.forget(settled) }
        }
        let active = cloud.values.filter { !$0.removed }
        await restoreConnections(Array(active))
        guard enabled() else { return }
        let local = await localRecords().filter { HonbakoSourceSetupPolicy.validate($0) && !$0.removed }
        guard enabled() else { return }
        let current = Dictionary(local.map { (HonbakoSourceSetupPolicy.key(for: $0), $0) }, uniquingKeysWith: { first, _ in first })
        for (key, record) in current {
            let changed = localSnapshot?[key].map { !HonbakoSourceSetupPolicy.sameSetup($0, record) } ?? false
            let readded = cloud[key]?.removed == true && localSnapshot != nil && localSnapshot?[key] == nil
            if cloud[key] == nil || changed || readded || retryKeys.contains(key) {
                if write(record, key: key, store: store, cloud: &cloud) { retryKeys.remove(key) }
                else { retryKeys.insert(key) }
            }
        }
        localSnapshot = current
        backupCount = cloud.values.filter { !$0.removed && $0.kind.isLibrarySource }.count
        let installedIDs = Set(local.filter { $0.kind.isLibrarySource }.map(\.id))
        let savedSources = Dictionary(cloud.values.filter { $0.kind.isLibrarySource && !$0.removed }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var pending = Dictionary(missingIDs.map { ($0, HonbakoSourceSetupRecovery(id: $0, record: savedSources[$0])) }, uniquingKeysWith: { first, _ in first })
        for record in cloud.values where !record.removed && record.kind.isLibrarySource && !installedIDs.contains(record.id) {
            pending[record.id] = .init(id: record.id, record: record)
        }
        let stillMissing = Set(await missingLibraryIDs())
        pending = pending.filter { !installedIDs.contains($0.key) || stillMissing.contains($0.key) }
        missing = pending.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        personalServers = local.filter { [.komga, .kavita, .suwayomi].contains($0.kind) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let here = Set(current.keys)
        func notHere(_ kind: HonbakoSourceSetupRecord.Kind) -> [HonbakoSourceSetupRecord] {
            cloud.filter { $0.value.kind == kind && !$0.value.removed && !here.contains($0.key) }.map(\.value)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        missingRepositories = notHere(.repository)
        missingExtensions = notHere(.javaExtension)
        store.synchronize()
    }

    func recordRemoval(id: String, repository: Bool) async {
        guard let store, enabled(), await accountAvailable(), enabled() else { return }
        let local = await localRecords()
        guard !local.contains(where: { $0.id == id && ($0.kind == .repository) == repository }), enabled() else { return }
        let template = HonbakoSourceSetupRecord(id: id, kind: repository ? .repository : .extensionPackage, name: id)
        let key = HonbakoSourceSetupPolicy.key(for: template)
        var cloud = cloudRecords(store)
        guard var record = cloud[key] else { return }
        record.removed = true
        _ = write(record, key: key, store: store, cloud: &cloud)
        localSnapshot?.removeValue(forKey: key)
        store.synchronize()
    }

    private func cloudRecords(_ store: any HonbakoSourceSetupCloudStore) -> [String: HonbakoSourceSetupRecord] {
        var result: [String: HonbakoSourceSetupRecord] = [:]
        var bytes = 0
        for key in store.keys.filter({ $0.hasPrefix(HonbakoSourceSetupPolicy.prefix) }).sorted().prefix(HonbakoSourceSetupPolicy.maxRecords) {
            guard let data = store.data(forKey: key) else { continue }
            bytes += data.count + key.utf8.count
            guard bytes <= HonbakoSourceSetupPolicy.maxTotalBytes else { lastError = String(localized: "Some connection details exceed iCloud’s backup limit."); break }
            if let record = HonbakoSourceSetupPolicy.decode(data, key: key) { result[key] = record }
        }
        return result
    }

    private func write(_ value: HonbakoSourceSetupRecord, key: String, store: any HonbakoSourceSetupCloudStore,
                       cloud: inout [String: HonbakoSourceSetupRecord]) -> Bool {
        if let saved = cloud[key], HonbakoSourceSetupPolicy.sameSetup(saved, value) { return true }
        var record = value
        record.updatedAt = .now
        guard let data = HonbakoSourceSetupPolicy.encode(record) else { return false }
        let keys = store.keys.filter { $0.hasPrefix(HonbakoSourceSetupPolicy.prefix) }
        let total = keys.reduce(0) { $0 + $1.utf8.count + (store.data(forKey: $1)?.count ?? 0) }
        let previous = store.data(forKey: key)?.count ?? 0
        guard keys.contains(key) || (keys.count < HonbakoSourceSetupPolicy.maxRecords && store.keys.count < 900),
              total - previous + data.count + (keys.contains(key) ? 0 : key.utf8.count) <= HonbakoSourceSetupPolicy.maxTotalBytes else {
            lastError = String(localized: "iCloud has no room for additional connection details.")
            return false
        }
        store.set(data, forKey: key)
        cloud[key] = record
        return true
    }
}

#if DEBUG
extension HonbakoSourceSetupSync {
    static let fixtureArgument = "-honbako-fixture-synced-extensions"

    static func fixture() -> HonbakoSourceSetupSync {
        let store = HonbakoMemorySourceSetupStore()
        let repository = "https://extensions.example.com/index.min.json"
        var records = [HonbakoSourceSetupRecord(id: repository, kind: .repository, name: "Example Extensions", repositoryURL: repository)]
        for (id, name) in [("alpha", "Alpha Comics"), ("beta", "Beta Manga"), ("gamma", "Gamma Library")] {
            records.append(.init(id: "com.example.extension.en.\(id)", kind: .javaExtension, name: name, version: 3, repositoryURL: repository))
        }
        for record in records {
            if let data = HonbakoSourceSetupPolicy.encode(record) { store.set(data, forKey: HonbakoSourceSetupPolicy.key(for: record)) }
        }
        let sync = HonbakoSourceSetupSync(store: store, enabled: { true }, accountAvailable: { true },
            localRecords: { [] }, restoreConnections: { _ in }, missingLibraryIDs: { [] })
        sync.isFixture = true
        return sync
    }
}

@MainActor
final class HonbakoMemorySourceSetupStore: HonbakoSourceSetupCloudStore {
    private var values: [String: Data] = [:]
    var keys: [String] { Array(values.keys) }
    func data(forKey key: String) -> Data? { values[key] }
    func set(_ value: Data, forKey key: String) { values[key] = value }
    func synchronize() -> Bool { true }
}
#endif
