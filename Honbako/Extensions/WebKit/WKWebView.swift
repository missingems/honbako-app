import WebKit

extension WKWebView {
    func getCookies(for domain: String? = nil) async -> [String: String] {
        let host = domain?.lowercased()
        let cookies = await configuration.websiteDataStore.httpCookieStore.allCookies()
        var values: [String: String] = [:]
        for cookie in cookies {
            if let host {
                let scope = cookie.domain.lowercased()
                let isDomainCookie = scope.hasPrefix(".")
                let name = isDomainCookie ? String(scope.dropFirst()) : scope
                guard host == name || (isDomainCookie && host.hasSuffix("." + name)) else { continue }
            }
            values[cookie.name] = cookie.value
        }
        return values
    }
}
