import Foundation

struct HonbakoSourceSetupRecovery: Identifiable, Equatable {
    let id: String
    let record: HonbakoSourceSetupRecord?

    var isExtension: Bool { id.hasPrefix("java.") }

    var name: String {
        record?.name ?? (isExtension ? String(localized: "An extension that isn’t installed") : String(localized: "A server that isn’t set up"))
    }

    static func rows(_ missing: [Self], extensions: Bool) -> [Self] {
        let ofKind = missing.filter { $0.isExtension == extensions }
        return ofKind.filter { $0.record != nil } + ofKind.filter { $0.record == nil }.prefix(1)
    }
}
