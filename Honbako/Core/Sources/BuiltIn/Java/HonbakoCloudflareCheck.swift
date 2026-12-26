#if HONBAKO_APP
import UIKit
import WebKit

@MainActor
final class HonbakoCloudflareCheck: UIViewController, WKNavigationDelegate {
    private static var running: [String: Task<Bool, Never>] = [:]

    @TaskLocal nonisolated static var mayInterrupt = true
    private static var closed: [String: Date] = [:]
    private static let closedFor: TimeInterval = 8
    private static let passes: Set = ["cf_clearance", "waf_pass", "aws-waf-token"]

    static func pass(url: URL, userAgent: String?) async -> Bool {
        guard mayInterrupt else { return false }
        let host = url.host?.lowercased() ?? url.absoluteString
        if let date = closed[host], Date().timeIntervalSince(date) < closedFor { return false }
        if let task = running[host] { return await task.value }
        let task = Task { await present(url: url, userAgent: userAgent) }
        running[host] = task
        defer { running[host] = nil }
        let passed = await task.value
        closed[host] = passed ? nil : Date()
        return passed
    }

    private static func present(url: URL, userAgent: String?) async -> Bool {
        guard let presenter = AppFront.top else { return false }
        let check = HonbakoCloudflareCheck(url: url, userAgent: userAgent)
        let navigation = UINavigationController(rootViewController: check)
        navigation.modalPresentationStyle = .fullScreen
        return await withCheckedContinuation { continuation in
            check.finish = { passed in
                navigation.presentingViewController?.dismiss(animated: true)
                continuation.resume(returning: passed)
            }
            presenter.present(navigation, animated: true)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                if navigation.presentingViewController == nil { check.complete(false) }
            }
        }
    }

    private let url: URL
    private let userAgent: String?
    private let webView: WKWebView
    private var finish: ((Bool) -> Void)?
    private var polling: Task<Void, Never>?

    private init(url: URL, userAgent: String?) {
        self.url = url
        self.userAgent = userAgent
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = url.host
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: String(localized: "Close"), image: UIImage(systemName: "xmark"),
            primaryAction: UIAction { [weak self] _ in self?.complete(false) }
        )
        webView.customUserAgent = userAgent
        webView.navigationDelegate = self
        webView.frame = view.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(webView)
        polling = Task { [weak self] in
            guard let self else { return }
            await forgetClearance()
            guard !Task.isCancelled else { return }
            webView.load(URLRequest(url: url))
            for _ in 0..<240 {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                if await keepClearance() { complete(true); return }
            }
            complete(false)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { if await keepClearance() { complete(true) } }
    }

    private func siteCookies() async -> [HTTPCookie] {
        guard let host = url.host?.lowercased() else { return [] }
        let everyCookie = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        return everyCookie.filter { ("." + host).hasSuffix("." + $0.domain.lowercased().drop { $0 == "." }) }
    }

    private func forgetClearance() async {
        for cookie in await siteCookies() where Self.passes.contains(cookie.name) {
            HTTPCookieStorage.shared.deleteCookie(cookie)
            HTTPCookieStorage.shared.deleteCookie(Self.outsideBrowser(cookie))
            await webView.configuration.websiteDataStore.httpCookieStore.deleteCookie(cookie)
        }
    }

    private func keepClearance() async -> Bool {
        let cookies = await siteCookies()
        guard cookies.contains(where: { Self.passes.contains($0.name) }) else { return false }
        for cookie in cookies { HTTPCookieStorage.shared.setCookie(Self.outsideBrowser(cookie)) }
        return true
    }

    nonisolated static func outsideBrowser(_ cookie: HTTPCookie) -> HTTPCookie {
        guard var properties = cookie.properties,
              properties.removeValue(forKey: HTTPCookiePropertyKey("StoragePartition")) != nil else { return cookie }
        return HTTPCookie(properties: properties) ?? cookie
    }

    private func complete(_ passed: Bool) {
        guard let finish else { return }
        self.finish = nil
        polling?.cancel()
        webView.stopLoading()
        finish(passed)
    }
}
#endif
