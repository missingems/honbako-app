import WebKit

actor UserAgentProvider {
    static let shared = UserAgentProvider()
    static let storageKey = "Honbako.UserAgent"

    private let defaults: UserDefaults
    private let system: String
    private let read: @Sendable () async -> String?
    private var lookup: Task<String?, Never>?

    init(defaults: UserDefaults = .standard, system: String = UserAgentProvider.system,
         read: @escaping @Sendable () async -> String? = { await UserAgentProvider.readUserAgent() }) {
        self.defaults = defaults
        self.system = system
        self.read = read
    }

    func getUserAgent() async -> String? {
        if let kept = (defaults.dictionary(forKey: Self.storageKey) as? [String: String])?[system] { return kept }
        if let lookup { return await lookup.value }
        let read = read
        let task = Task { await read() }
        lookup = task
        let result = await task.value
        lookup = nil
        if let result { defaults.set([system: result], forKey: Self.storageKey) }
        return result
    }

    static let system = HonbakoDeviceModel.identifier + "|" + ProcessInfo.processInfo.operatingSystemVersionString

    @MainActor
    static func readUserAgent() async -> String? {
        let webView = WKWebView(frame: .zero)
        let value = try? await webView.evaluateJavaScript("navigator.userAgent")
        return value as? String
    }
}
