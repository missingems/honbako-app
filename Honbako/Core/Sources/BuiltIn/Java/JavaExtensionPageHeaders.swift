#if HONBAKO_APP
import Foundation

struct JavaExtensionPageHeaders {
    private static let harmless: Set<String> = [
        "accept", "accept-language", "accept-encoding", "cache-control", "connection", "dnt", "origin", "referer",
        "sec-fetch-dest", "sec-fetch-mode", "sec-fetch-site", "user-agent"
    ]

    private let file: URL
    private lazy var hosts = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: [String: String]].self, from: $0) } ?? [:]

    init(file: URL) { self.file = file }

    mutating func headers(for host: String) -> [String: String]? { hosts[host] }

    mutating func keep(_ headers: [String: String], for host: String) {
        let kept = Self.isHarmless(headers) ? headers : nil
        guard hosts[host] != kept else { return }
        hosts[host] = kept
        guard let data = try? JSONEncoder().encode(hosts) else { return }
        file.deletingLastPathComponent().makeFolder()
        try? data.write(to: file, options: .atomic)
    }

    static func isHarmless(_ headers: [String: String]) -> Bool {
        headers.allSatisfy { name, value in
            let name = name.lowercased()
            guard harmless.contains(name) else { return false }
            guard name == "referer" || name == "origin", let url = URL(string: value), url.host() != nil else { return true }
            return HonbakoKeptPageLists.isPlain(url)
        }
    }
}
#endif
