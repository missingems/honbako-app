import CryptoKit
import Foundation
import WebKit

extension WKWebsiteDataStore {
    @MainActor
    static func forSource(key: String) -> WKWebsiteDataStore {
        WKWebsiteDataStore(forIdentifier: sourceIdentifier(key: key))
    }

    static func sourceIdentifier(key: String) -> UUID {
        let digest = SHA256.hash(data: Data("Honbako.SourceWebsiteData.\(key)".utf8))
        var id = UUID().uuid
        withUnsafeMutableBytes(of: &id) { $0.copyBytes(from: Array(digest.prefix(16))) }
        id.6 = id.6 % 16 + 0x50
        id.8 = id.8 % 64 + 0x80
        return UUID(uuid: id)
    }

    @MainActor
    func eraseEverything() async {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await dataRecords(ofTypes: types)
        await removeData(ofTypes: types, for: records)
    }
}
