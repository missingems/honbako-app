import Foundation
import HonbakoKit

enum HonbakoShelfAddresses {
    struct PrivateAddress: Error {}

    private static let gap = "<key>"

    static func hidingKeys(in books: [HonbakoBook]) throws -> [HonbakoBook] {
        try books.map { book in
            if [book.manga.url, book.lastReadChapter?.url].contains(where: { $0.map { isPrivate($0.absoluteString) } ?? false }) {
                throw PrivateAddress()
            }
            return try rewriting(book) { address in
                guard isPrivate(address) || address.contains(gap) else { return address }
                guard let key = key(of: book.sourceKey), !address.contains(gap),
                      !isPrivate(address.replacingOccurrences(of: key, with: "")) else { throw PrivateAddress() }
                return address.replacingOccurrences(of: key, with: gap)
            }
        }
    }

    static func puttingKeysBack(in books: [HonbakoBook]) throws -> [HonbakoBook] {
        try books.map { book in
            try rewriting(book) { address in
                guard address.contains(gap) else { return address }
                guard let key = key(of: book.sourceKey), isOnServer(address, of: book.sourceKey) else { throw PrivateAddress() }
                return address.replacingOccurrences(of: gap, with: key)
            }
        }
    }

    private static func rewriting(_ book: HonbakoBook, _ rewrite: (String) throws -> String) rethrows -> HonbakoBook {
        var manga = book.manga, chapter = book.lastReadChapter
        manga.cover = try book.manga.cover.map(rewrite)
        chapter?.thumbnail = try book.lastReadChapter?.thumbnail.map(rewrite)
        guard manga.cover != book.manga.cover || chapter?.thumbnail != book.lastReadChapter?.thumbnail else { return book }
        return book.updating(manga: manga, lastReadChapter: chapter)
    }

    private static func key(of sourceKey: String) -> String? {
        guard sourceKey.hasPrefix(KavitaSource.sourceKeyPrefix + ".") else { return nil }
        let key = KavitaServer(account: ServerAccount(key: sourceKey)).pictureKey
        return key.isEmpty ? nil : ServerCall.escaped(key)
    }

    private static func isOnServer(_ address: String, of sourceKey: String) -> Bool {
        let account = ServerAccount(key: sourceKey)
        let servers = [try? account.address()].compactMap(\.self) + account.otherAddresses
        return servers.contains { address.hasPrefix($0.absoluteString) }
    }

    private static let loginNames = ["key", "token", "auth", "sig", "secret", "pass", "session", "jwt", "login"]

    static func isPrivate(_ address: String) -> Bool {
        guard let parts = URLComponents(string: address) else { return true }
        if parts.user != nil || parts.password != nil { return true }
        if parts.path.split(separator: "/").contains(where: { $0.hasPrefix("eyJ") }) { return true }
        return (parts.queryItems ?? []).contains(where: isPrivate) || parts.fragment.map(isLong) ?? false
    }

    private static func isPrivate(_ item: URLQueryItem) -> Bool {
        guard let value = item.value else { return isLong(item.name) }
        guard !value.isEmpty else { return false }
        let name = item.name.lowercased()
        if loginNames.contains(where: name.contains) { return true }
        return value.contains("://") ? isPrivate(value) : isLong(value)
    }

    private static func isLong(_ text: String) -> Bool { text.count > 16 && !text.allSatisfy(\.isNumber) }
}
