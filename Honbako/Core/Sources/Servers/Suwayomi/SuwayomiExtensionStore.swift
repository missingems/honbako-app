import HonbakoKit
import Foundation

struct SuwayomiExtensionStore: Sendable {
    let server: String
    var expectedServer: URL? = nil

    struct Store: Decodable, Equatable, Hashable, Sendable {
        let name: String
        let indexUrl: String
    }

    struct Extension: Decodable, Equatable, Identifiable, Sendable {
        let pkgName: String
        let name: String
        let lang: String
        let versionName: String
        let isInstalled: Bool
        let hasUpdate: Bool
        let isObsolete: Bool
        let iconUrl: String?
        let contentWarning: String?
        let extensionStore: Store?

        var id: String { pkgName }
        var isAdult: Bool { contentWarning.map { $0 != "SAFE" } ?? false }
    }

    enum Change: String, Sendable {
        case install, uninstall, update
    }

    private var connection: SuwayomiServer { SuwayomiServer(server, agreed: expectedServer) }

    private static let parts = """
        pkgName name lang versionName isInstalled hasUpdate isObsolete iconUrl contentWarning
        extensionStore { name indexUrl }
        """

    func stores() async throws -> [Store] {
        try await connection.ask(.init("query Stores { extensionStores { nodes { name indexUrl } } }")) { said, _ in
            try said.extensionStores.nodes.reading()
        }
    }

    func addStore(url: URL) async throws -> Store {
        let before = try await stores()
        if let existing = before.first(where: { $0.indexUrl == url.absoluteString }) { return existing }
        try Task.checkCancellation()
        let answer = try await connection.tell(.init(
            "mutation AddStore($url: String!) { addExtensionStore(input: {indexUrl: $url}) { clientMutationId } }", about: ["url": .text(url.absoluteString)]))
        let refusal = answer.refusal.map(SourceError.message)
        let after = try await stores()
        if let added = after.first(where: { !before.contains($0) }) { return added }
        let repository = Self.repositoryIdentity(url)
        if let existing = after.first(where: { URL(string: $0.indexUrl).map(Self.repositoryIdentity) == repository }) {
            return existing
        }
        throw refusal ?? SourceError.message(String(localized: "Your server couldn’t add this repository."))
    }

    func removeStore(_ store: Store) async throws {
        try await connection.ask(.init(
            "mutation RemoveStore($url: String!) { removeExtensionStore(input: {indexUrl: $url}) { clientMutationId } }", about: ["url": .text(store.indexUrl)]
        )) { said, _ in
            guard case .fields = said else { throw JSON.Missing(what: "data") }
        }
    }

    func extensions() async throws -> [Extension] {
        try await connection.ask(.init("mutation Extensions { fetchExtensions(input: {}) { extensions { \(Self.parts) } } }")) { said, _ in
            try said.fetchExtensions.extensions.reading()
        }
    }

    func apply(_ change: Change, to pkgName: String) async throws -> Extension {
        let question = SuwayomiServer.Question("""
            mutation UpdateExtension($id: String!, $patch: UpdateExtensionPatchInput!) {
              updateExtension(input: {id: $id, patch: $patch}) { extension { \(Self.parts) } }
            }
            """, about: ["id": .text(pkgName), "patch": .fields([change.rawValue: true])])
        return try await connection.ask(question) { said, _ in
            guard case .fields = said.updateExtension else { throw JSON.Missing(what: "updateExtension") }
            guard !said.updateExtension.extension.isNull else {
                throw SourceError.message(String(localized: "Your server couldn’t change this extension."))
            }
            return try said.updateExtension.extension.reading()
        }
    }

    static func repositoryIdentity(_ url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        let parts = url.path.split(separator: "/").map(String.init)
        if ["raw.githubusercontent.com", "github.com"].contains(host), parts.count >= 2 {
            return "github:\(parts[0].lowercased())/\(parts[1].lowercased())"
        }
        return host + url.deletingLastPathComponent().path
    }

    static func isExtensionRepository(url: URL, data: Data?) -> Bool {
        if url.pathExtension.lowercased() == "pb" { return true }
        guard let data, let json = try? JSONSerialization.jsonObject(with: data) else { return false }
        if let object = json as? [String: Any] {
            return object["index_v2"] != nil || (object["meta"] as? [String: Any])?["signingKeyFingerprint"] != nil
        }
        if let entries = json as? [[String: Any]], let first = entries.first {
            return first["pkg"] != nil && first["apk"] != nil
        }
        return false
    }

    static func servers() async -> [(key: String, name: String)] {
        await SourceList.shared.sources()
            .filter { SourceKey.isSuwayomiServer($0.key) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { ($0.key, $0.name) }
    }
}
