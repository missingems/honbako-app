import Foundation
import os

enum OwnName {
    static let header = "User-Agent"
    static let value = "Honbako/" + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1")
    private static let hosts = OSAllocatedUnfairLock<Set<String>>(initialState: [])

    static func isWanted(by url: URL?) -> Bool {
        guard let host = url?.host?.lowercased() else { return false }
        return hosts.withLock { $0.contains(host) }
    }

    static func again(_ request: URLRequest?, sentTo place: URL?) -> URLRequest? {
        guard var request, let url = request.url, let host = url.host?.lowercased(), asksForBrowser(place, instead: url),
              request.value(forHTTPHeaderField: header) != value else { return nil }
        hosts.withLock { _ = $0.insert(host) }
        request.setValue(value, forHTTPHeaderField: header)
        return request
    }

    static func asksForBrowser(_ place: URL?, instead url: URL) -> Bool {
        guard let place, place.lastPathComponent == "challenge",
              var back = URLComponents(url: place, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "src" })?.value
        else { return false }
        back = back.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/").replacingOccurrences(of: " ", with: "+")
        back += String(repeating: "=", count: (4 - back.count % 4) % 4)
        guard let data = Data(base64Encoded: back), let wanted = URL(string: String(decoding: data, as: UTF8.self)) else { return false }
        return wanted.host?.lowercased() == url.host?.lowercased()
    }
}
