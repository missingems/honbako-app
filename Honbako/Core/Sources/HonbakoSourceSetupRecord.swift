import Foundation

struct HonbakoSourceSetupRecord: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case repository, local, komga, kavita, suwayomi, extensionPackage
        case javaExtension
    }

    var schemaVersion = 1
    let id: String
    let kind: Kind
    var name: String
    var version: Int?
    var serverURL: String?
    var repositoryURL: String?
    var packageURL: String?
    var packageSHA256: String?
    var disabled = false
    var removed = false
    var updatedAt = Date.now
}

extension HonbakoSourceSetupRecord.Kind {
    var isLibrarySource: Bool { self != .repository && self != .javaExtension }
}
