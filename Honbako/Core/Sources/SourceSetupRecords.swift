import CoreData
import Foundation
import HonbakoKit

extension SourceList {
    func setupRecords() async -> [HonbakoSourceSetupRecord] {
        let off = Choices.sourcesOff.value
        var records = await SavedSource.all().map { saved in
            var record = HonbakoSourceSetupRecord(id: saved.key, kind: saved.kind.recorded, name: saved.name,
                                                  serverURL: saved.kind == .files ? nil : saved.address)
            record.disabled = off.contains(saved.key)
            return record
        }.filter(HonbakoSourceSetupPolicy.validate)
        #if HONBAKO_JAVA_EXTENSIONS
        if JavaExtensionRuntime.isAvailable {
            records += JavaExtensionSetupSync.localRecords(repositories: JavaExtensionRepositories.all(), installed: JavaExtensionLibrary.installed(),
                hasFile: { FileManager.default.fileExists(atPath: JavaExtensionLibrary.file(for: $0).path) })
        }
        #endif
        return records
    }

    func adopt(_ records: [HonbakoSourceSetupRecord]) async {
        #if HONBAKO_JAVA_EXTENSIONS
        if JavaExtensionRuntime.isAvailable, let added = try? JavaExtensionRepositories.adopt(records), !added.isEmpty {
            NotificationCenter.default.post(name: .sourcesChanged, object: nil)
        }
        #endif
        await adopt(records.filter { !$0.removed && HonbakoSourceSetupPolicy.validate($0) }.compactMap { record in
            SavedSource(record).map { ($0, record.disabled) }
        })
    }

    func missingFromLibrary() async -> [String] {
        let here = Set(await entries(withExtensions: false).map(\.key))
        let wanted = await LibraryDatabase.shared.container.offMain { context in
            Set(context.shelf.compactMap { $0.manga?.sourceId })
        }
        return wanted.subtracting(here).filter { !$0.hasPrefix("honbako.") && HonbakoSourceSetupPolicy.sourceID($0) }.sorted()
    }
}

private extension SavedSource {
    init?(_ record: HonbakoSourceSetupRecord) {
        guard let kind = [Kind.komga, .files, .kavita, .suwayomi].first(where: { $0.recorded == record.kind }) else { return nil }
        guard kind != .files else { self = .files; return }
        guard let address = record.serverURL else { return nil }
        self.init(kind: kind, key: record.id, name: record.name, address: address)
    }
}

private extension SavedSource.Kind {
    var recorded: HonbakoSourceSetupRecord.Kind {
        switch self {
        case .files: .local
        case .komga: .komga
        case .kavita: .kavita
        case .suwayomi: .suwayomi
        }
    }
}
