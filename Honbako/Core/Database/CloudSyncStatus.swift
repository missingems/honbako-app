import CloudKit
import Combine
import CoreData
import UIKit

@MainActor
final class CloudSyncStatus: ObservableObject {
    static let shared = CloudSyncStatus()

    @Published private(set) var accountStatus: CKAccountStatus?
    @Published private(set) var checkingAccount = false
    @Published private(set) var enabledAtLaunch = false
    @Published private(set) var activeEvents: Set<UUID> = []
    @Published private var accountError: String?
    @Published private var storeError: String?
    @Published private var syncErrors: [Int: Failure] = [:]
    private var syncError: Failure? { syncErrors.min { $0.key < $1.key }?.value }
    var lastError: String? { storeError ?? accountError ?? syncError?.message }
    var lastErrorDetails: String? { storeError ?? accountError == nil ? syncError?.details : nil }

    struct Failure: Equatable { let message, details: String }
    @Published private(set) var lastUpload: Date?
    @Published private(set) var lastDownload: Date?

    private var started = false
    private var cancellables: Set<AnyCancellable> = []
    private let uploadKey = "Flag.iCloud.lastUpload"
    private let downloadKey = "Flag.iCloud.lastDownload"

    private init() {
        lastUpload = UserDefaults.standard.object(forKey: uploadKey) as? Date
        lastDownload = UserDefaults.standard.object(forKey: downloadKey) as? Date
    }

    var configured: Bool { LibraryDatabase.cloudContainer != nil }

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.publisher(for: NSPersistentCloudKitContainer.eventChangedNotification)
            .sink { [weak self] notification in
                guard let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event else { return }
                Task { @MainActor in self?.record(event) }
            }
            .store(in: &cancellables)
        Publishers.Merge(
            NotificationCenter.default.publisher(for: .CKAccountChanged),
            NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
        )
        .sink { [weak self] _ in
            Task { @MainActor in await self?.refreshAccount() }
        }
        .store(in: &cancellables)
        Task {
            enabledAtLaunch = await LibraryDatabase.ready().isMirrored
            await refreshAccount()
        }
    }

    func preferencesChanged() {
        objectWillChange.send()
        writeDiagnostics()
    }

    func refreshAccount() async {
        guard !checkingAccount else { return }
        guard let identifier = LibraryDatabase.cloudContainer else {
            AppNotes.iCloudIsThere.value = false
            accountError = NSLocalizedString("icloud.unavailableInThisCopy")
            writeDiagnostics()
            return
        }
        checkingAccount = true
        writeDiagnostics()
        defer {
            checkingAccount = false
            writeDiagnostics()
        }
        do {
            let status = try await CKContainer(identifier: identifier).accountStatus()
            accountStatus = status
            accountError = nil
            AppNotes.iCloudIsThere.value = status == .available
        } catch {
            accountStatus = .couldNotDetermine
            AppNotes.iCloudIsThere.value = false
            accountError = Self.failure(error).message
        }
    }

    func recordStoreError(_ error: Error) {
        storeError = error.localizedDescription
        writeDiagnostics()
    }

    private func record(_ event: NSPersistentCloudKitContainer.Event) {
        defer { writeDiagnostics() }
        if event.endDate == nil {
            activeEvents.insert(event.identifier)
            return
        }
        activeEvents.remove(event.identifier)
        if let error = event.error {
            let failure = Self.failure(error)
            syncErrors[event.type.rawValue] = failure
            AppLog.problem("iCloud sync (\(event.type.rawValue)): \(failure.details)")
            return
        }
        guard event.succeeded else { return }
        syncErrors[event.type.rawValue] = nil
        switch event.type {
            case .export:
                lastUpload = event.endDate
                UserDefaults.standard.set(event.endDate, forKey: uploadKey)
            case .import:
                lastDownload = event.endDate
                UserDefaults.standard.set(event.endDate, forKey: downloadKey)
            case .setup:
                break
            @unknown default:
                break
        }
    }

    private func writeDiagnostics() {
#if DEBUG
        let account: String
        switch accountStatus {
            case .available: account = "available"
            case .noAccount: account = "noAccount"
            case .restricted: account = "restricted"
            case .temporarilyUnavailable: account = "temporarilyUnavailable"
            case .couldNotDetermine: account = "couldNotDetermine"
            case .none: account = "notChecked"
            @unknown default: account = "unknown"
        }
        CloudSyncDiagnostics.write(
            enabledAtLaunch: enabledAtLaunch,
            configured: configured,
            accountStatus: account,
            checkingAccount: checkingAccount,
            activeEventCount: activeEvents.count,
            lastUpload: lastUpload,
            lastDownload: lastDownload,
            lastError: lastError
        )
#endif
    }

    static func reason(_ error: Error) -> Error {
        var error = error
        for _ in 0..<8 {
            let inside: [Error]
            if let cloud = error as? CKError, let parts = cloud.partialErrorsByItemID, !parts.isEmpty {
                inside = Array(parts.values)
            } else {
                let plain = error as NSError
                inside = [plain.userInfo[NSUnderlyingErrorKey] as? Error].compactMap(\.self) + (plain.userInfo[NSDetailedErrorsKey] as? [Error] ?? [])
            }
            let telling = inside.filter { ($0 as? CKError)?.code != .batchRequestFailed }
            guard let next = telling.min(by: { ($0 as NSError).code < ($1 as NSError).code }) else { return error }
            if let cloud = error as? CKError, cloud.code != .partialFailure { return error }
            error = next
        }
        return error
    }

    static func failure(_ error: Error) -> Failure {
        let reason = reason(error), plain = reason as NSError
        return .init(message: message(for: reason), details: "\(plain.domain) \(plain.code): \(plain.localizedDescription)")
    }

    private static func message(for error: Error) -> String {
        guard let cloudError = error as? CKError else { return NSLocalizedString("icloud.failed") }
        let key: String
        switch cloudError.code {
            case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy:
                key = "icloud.waiting"
            case .quotaExceeded:
                key = "icloud.storageFull"
            case .notAuthenticated:
                key = "icloud.noAccount"
            case .badContainer, .missingEntitlement, .permissionFailure:
                key = "icloud.unavailableInThisCopy"
            default:
                key = "icloud.failed"
        }
        return NSLocalizedString(key)
    }
}
