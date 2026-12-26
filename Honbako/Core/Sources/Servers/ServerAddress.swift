import Foundation

struct ServerAddress: Hashable, Sendable {
    let url: URL

    var shown: String { String(url.absoluteString.dropLast()) }

    init?(_ typed: String) {
        let usualPorts = ["http": 80, "https": 443]
        guard var parts = URLComponents(string: typed.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), let usualPort = usualPorts[scheme],
              let host = parts.host, !host.isEmpty else { return nil }
        let extras = [parts.user, parts.password, parts.query, parts.fragment].compactMap(\.self)
        guard extras.isEmpty, (1...65535).contains(parts.port ?? usualPort) else { return nil }
        (parts.scheme, parts.host) = (scheme, host.lowercased())
        if parts.port == usualPort { parts.port = nil }
        parts.percentEncodedPath = Self.closed(parts.percentEncodedPath)
        guard let url = parts.url else { return nil }
        self.url = url
    }

    static func closed(_ text: String) -> String {
        String(text.reversed().drop { $0 == "/" }.reversed()) + "/"
    }
}
