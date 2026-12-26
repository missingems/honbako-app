#if HONBAKO_APP && HONBAKO_JAVA_WEB
import Foundation
import WebKit

final class JavaExtensionWebPage: NSObject, @unchecked Sendable {
    private let mailbox = Mailbox()
    private let blockedSites: [String]
    @MainActor private var page: Page?
    @MainActor private var work: Task<Void, Never>?

    init(blockedSites: [String]) {
        self.blockedSites = blockedSites
        super.init()
    }

    func next() -> [String: Any] { mailbox.next() }

    func perform(_ operation: String, _ question: [String: Any]) {
        let request = Request(operation: operation, fields: question)
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                let before = work
                work = Task { [weak self] in
                    await before?.value
                    await self?.run(request)
                }
            }
        }
    }

    func close() {
        mailbox.close()
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                work?.cancel()
                page?.close()
                page = nil
            }
        }
    }

    private struct Request: @unchecked Sendable {
        let operation: String
        let fields: [String: Any]
    }

    @MainActor private func run(_ request: Request) async {
        guard !mailbox.isClosed else { return }
        if page == nil {
            guard let rules = await Self.rules(refusing: blockedSites) else {
                mailbox.put(["event": "failed", "message": "Web pages can't be limited in this version"])
                return
            }
            guard !mailbox.isClosed else { return }
            page = Page(rules: rules, blockedSites: blockedSites, mailbox: mailbox)
            guard page != nil else {
                mailbox.put(["event": "nowhere"])
                return
            }
        }
        await page?.perform(request.operation, request.fields)
    }

    private static let checks = ["challenges\\.cloudflare\\.com", "[^/]*\\.hcaptcha\\.com", "hcaptcha\\.com", "[^/]*\\.recaptcha\\.net",
                                 "[^/]*\\.awswaf\\.com", "[^/]*\\.geetest\\.com"]
    private static let checkPaths = ["^[a-z]+://[^/]*google\\.com/recaptcha/", "^[a-z]+://[^/]+/cdn-cgi/challenge-platform/"]
    private static let checkScripts = #"^https://(challenges\.cloudflare\.com|([^/]+\.)?hcaptcha\.com|([^/]+\.)?recaptcha\.net|www\.google\.com/recaptcha|[^/]+\.awswaf\.com|[^/]+/cdn-cgi/challenge-platform/h/[a-z]/orchestrate)/"#

    static func isCheck(_ response: HTTPURLResponse) -> Bool {
        if response.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() == "challenge" { return true }
        return ["challenge", "captcha"].contains(response.value(forHTTPHeaderField: "x-amzn-waf-action")?.lowercased() ?? "")
    }

    @MainActor private static func rules(refusing sites: [String]) async -> WKContentRuleList? {
        if let compiled, compiled.sites == sites { return compiled.rules }
        let start = "^[a-z]+://([^/]*@)?", end = "[:/]"
        let part = "[0-9]+", rest = "\\.\(part)\\.\(part)\\.\(part)", tail = "\\.\(part)\\.\(part)"
        var hosts = ["localhost", "[^/]*\\.localhost", "[^/]*\\.local", "[^/]*\\.internal", "\\[[^/]*", "[^/.:@]+",
                     "127\(rest)", "10\(rest)", "0\(rest)", "192\\.168\(tail)", "169\\.254\(tail)",
                     "172\\.1[6-9]\(tail)", "172\\.2[0-9]\(tail)", "172\\.3[01]\(tail)",
                     "100\\.6[4-9]\(tail)", "100\\.[7-9][0-9]\(tail)", "100\\.1[01][0-9]\(tail)", "100\\.12[0-7]\(tail)"]
        for site in sites where site.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) {
            let name = site.replacingOccurrences(of: ".", with: "\\.")
            hosts += [name, "[^/]*\\.\(name)"]
        }
        let filters = (hosts + checks).map { start + $0 + end } + checkPaths
        let list = filters.map { ["trigger": ["url-filter": $0], "action": ["type": "block"]] }
        guard let json = try? JSONSerialization.data(withJSONObject: list) else { return nil }
        let rules = try? await WKContentRuleListStore.default()?.compileContentRuleList(
            forIdentifier: "honbako-extension-pages", encodedContentRuleList: String(decoding: json, as: UTF8.self))
        if let rules { compiled = (sites, rules) }
        return rules ?? nil
    }
    @MainActor private static var compiled: (sites: [String], rules: WKContentRuleList)?

    static func refuses(_ url: URL, blockedSites: [String]) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return true }
        if ["about", "blob", "data"].contains(scheme) { return false }
        guard scheme == "https" || scheme == "http", var host = url.host()?.lowercased(), !host.isEmpty else { return true }
        while host.hasSuffix(".") { host.removeLast() }
        if host.contains(":") || !host.contains(".") || [".localhost", ".local", ".internal"].contains(where: host.hasSuffix) { return true }
        let numbers = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        if numbers.count == 4, let first = numbers[0], let second = numbers[1], numbers[2] != nil, numbers[3] != nil {
            if [0, 10, 127].contains(first) || first >= 224 || (first == 192 && second == 168) || (first == 169 && second == 254)
                || (first == 172 && (16...31).contains(second)) || (first == 100 && (64...127).contains(second)) { return true }
        }
        return blockedSites.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private final class Mailbox: @unchecked Sendable {
        private let condition = NSCondition()
        private var events: [[String: Any]] = []
        private var closed = false
        var isClosed: Bool { condition.withLock { closed } }

        func put(_ event: [String: Any]) {
            condition.withLock {
                guard !closed, events.count < 5000 else { return }
                events.append(event)
                condition.signal()
            }
        }

        func close() { condition.withLock { closed = true; events = []; condition.broadcast() } }

        func next() -> [String: Any] {
            condition.lock()
            defer { condition.unlock() }
            let end = Date(timeIntervalSinceNow: 20)
            while events.isEmpty, !closed { guard condition.wait(until: end) else { return ["event": "none"] } }
            return closed ? ["event": "closed"] : events.removeFirst()
        }
    }

    @MainActor private final class Page: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKHTTPCookieStoreObserver {
        private let view: WKWebView
        private let blockedSites: [String]
        private let mailbox: Mailbox
        private let secret = UUID().uuidString
        private var bound: [String: [String: Bool]] = [:]
        private var calls: [Int: (String?) -> Void] = [:]
        private var call = 0
        private var sent: Set<String> = []
        private var arrival: CheckedContinuation<Void, Never>?
        #if canImport(AppKit) && !canImport(UIKit)
        private var window: NSWindow?
        #endif

        init?(rules: WKContentRuleList, blockedSites: [String], mailbox: Mailbox) {
            self.blockedSites = blockedSites
            self.mailbox = mailbox
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.mediaTypesRequiringUserActionForPlayback = .all
            configuration.preferences.inactiveSchedulingPolicy = .none
            configuration.userContentController.add(rules)
            view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
            super.init()
            view.navigationDelegate = self
            view.uiDelegate = self
            configuration.userContentController.add(WeakHandler(self), name: "honbako")
            configuration.websiteDataStore.httpCookieStore.add(self)
            install()
            guard show() else { close(); return nil }
        }

        private func show() -> Bool {
            #if canImport(UIKit)
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let scene = scenes.first(where: { $0.activationState == .foregroundActive })
                ?? scenes.first(where: { $0.activationState == .foregroundInactive }),
                let window = scene.keyWindow ?? scene.windows.first else { return false }
            window.insertSubview(view, at: 0)
            return true
            #else
            window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window?.contentView = view
            return true
            #endif
        }

        private func arrived() {
            arrival?.resume()
            arrival = nil
        }

        func close() {
            arrived()
            view.stopLoading()
            view.navigationDelegate = nil
            view.uiDelegate = nil
            view.configuration.websiteDataStore.httpCookieStore.remove(self)
            view.configuration.userContentController.removeAllScriptMessageHandlers()
            view.configuration.userContentController.removeAllUserScripts()
            for answer in calls.values { answer(nil) }
            calls = [:]
            view.removeFromSuperview()
        }

        func perform(_ operation: String, _ fields: [String: Any]) async {
            switch operation {
                case "load", "html":
                    guard let url = (fields["url"] as? String).flatMap({ URL(string: $0) }), !JavaExtensionWebPage.refuses(url, blockedSites: blockedSites) else {
                        mailbox.put(["event": "failed", "message": "The page can't be opened"])
                        return
                    }
                    view.customUserAgent = fields["agent"] as? String
                    await keep(fields["cookies"] as? [String] ?? [], for: url)
                    if operation == "html" {
                        view.loadHTMLString(fields["html"] as? String ?? "", baseURL: url)
                        if fields["wait"] as? Bool == true { await withCheckedContinuation { arrival = $0 } }
                        return
                    }
                    var request = URLRequest(url: url)
                    for (name, value) in fields["headers"] as? [String: String] ?? [:] { request.setValue(value, forHTTPHeaderField: name) }
                    if let body = (fields["body"] as? String).flatMap({ Data(base64Encoded: $0) }) {
                        request.httpMethod = "POST"
                        request.httpBody = body
                        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                    }
                    view.load(request)
                case "run":
                    let number = fields["number"] as? Int
                    view.evaluateJavaScript(fields["source"] as? String ?? "") { [mailbox] value, _ in
                        guard let number else { return }
                        mailbox.put(["event": "result", "number": number, "value": Self.json(value)])
                    }
                case "bind":
                    guard let name = fields["name"] as? String else { return }
                    bound[name] = fields["methods"] as? [String: Bool]
                    install()
                case "answer":
                    guard let number = fields["number"] as? Int else { return }
                    calls.removeValue(forKey: number)?(Self.json(fields["value"]))
                case "stop": view.stopLoading()
                case "reload": view.reload()
                default: break
            }
        }

        private static func json(_ value: Any?) -> String {
            guard let value, JSONSerialization.isValidJSONObject([value]),
                  let data = try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed) else { return "null" }
            return String(decoding: data, as: UTF8.self)
        }

        private static func quoted(_ text: String) -> String {
            String(decoding: (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8), as: UTF8.self)
        }

        private func install() {
            let controller = view.configuration.userContentController
            controller.removeAllUserScripts()
            let objects = (try? JSONSerialization.data(withJSONObject: bound)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            controller.addUserScript(WKUserScript(source: """
            (() => {
                const handler = window.webkit.messageHandlers.honbako, say = m => { try { handler.postMessage(m) } catch (e) {} };
                const ask = window.prompt.bind(window), objects = \(objects);
                const plain = a => Array.from(a, v => v === undefined || typeof v === 'function' ? null : v);
                for (const name in objects) {
                    const object = {};
                    for (const method in objects[name]) object[method] = objects[name][method]
                        ? (...a) => { const r = ask('\(secret)', JSON.stringify([name, method, plain(a)])); return r ? JSON.parse(r) : null }
                        : (...a) => { say({ kind: 'call', name, method, text: JSON.stringify(plain(a)) }) };
                    Object.defineProperty(window, name, { value: object, writable: true, configurable: true });
                }
                const text = v => { try { return typeof v === 'string' ? v : v instanceof Error ? String(v) : JSON.stringify(v) ?? String(v) } catch (e) { return String(v) } };
                for (const level of ['log', 'info', 'warn', 'error', 'debug']) {
                    const was = console[level];
                    console[level] = function (...a) { say({ kind: 'console', level, text: a.map(text).join(' ').slice(0, 100000) }); return was.apply(this, a) };
                }
                for (const name of ['RTCPeerConnection', 'webkitRTCPeerConnection']) try { delete window[name] } catch (e) {}
                const check = new RegExp(\(Self.quoted(JavaExtensionWebPage.checkScripts)));
                addEventListener('error', e => { if (check.test(String(e.target?.src ?? ''))) say({ kind: 'check' }) }, true);
                const answered = (url, header) => {
                    if (header('cf-mitigated') === 'challenge' || ['challenge', 'captcha'].includes(header('x-amzn-waf-action'))) say({ kind: 'check', url });
                };
                const asked = (url, method, headers) => {
                    try { say({ kind: 'request', url: new URL(url, document.baseURI).href, method: String(method || 'GET').toUpperCase(), headers }) } catch (e) {}
                };
                const fetched = window.fetch;
                if (fetched) window.fetch = function (input, init) {
                    try {
                        const from = input instanceof Request ? input : null;
                        asked(from ? from.url : String(input), init?.method ?? from?.method, Object.fromEntries(new Headers(init?.headers ?? from?.headers ?? {})));
                    } catch (e) {}
                    const answer = fetched.apply(this, arguments);
                    answer.then(r => answered(r.url, n => r.headers.get(n)), () => {});
                    return answer;
                };
                const X = XMLHttpRequest.prototype, open = X.open, header = X.setRequestHeader, send = X.send, about = new WeakMap();
                X.open = function (method, url) { about.set(this, { method, url, headers: {} }); return open.apply(this, arguments) };
                X.setRequestHeader = function (name, value) { const a = about.get(this); if (a) a.headers[name] = String(value); return header.apply(this, arguments) };
                X.send = function () {
                    const a = about.get(this);
                    if (a) asked(a.url, a.method, a.headers);
                    this.addEventListener('load', () => { try { answered(this.responseURL, n => this.getResponseHeader(n)) } catch (e) {} });
                    return send.apply(this, arguments);
                };
            })();
            """, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            switch body["kind"] as? String {
                case "call":
                    guard let text = body["text"] as? String, text.utf8.count <= 4 * 1024 * 1024,
                          let given = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any] else { return }
                    mailbox.put(["event": "call", "name": body["name"] ?? "", "method": body["method"] ?? "", "arguments": given])
                case "console":
                    mailbox.put(["event": "console", "level": body["level"] ?? "log", "message": body["text"] ?? ""])
                case "check":
                    let asked = (body["url"] as? String).flatMap { URL(string: $0) }.flatMap {
                        ["http", "https"].contains($0.scheme) && !JavaExtensionWebPage.refuses($0, blockedSites: blockedSites) ? $0 : nil
                    }
                    mailbox.put(["event": "check", "url": (asked ?? view.url)?.absoluteString ?? ""])
                case "request":
                    mailbox.put(["event": "request", "url": body["url"] ?? "", "method": body["method"] ?? "GET", "headers": body["headers"] ?? [:]])
                default: break
            }
        }

        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void) {
            guard prompt == secret, let text = defaultText, text.utf8.count <= 4 * 1024 * 1024,
                  let given = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any], given.count == 3 else {
                completionHandler(nil)
                return
            }
            call += 1
            calls[call] = completionHandler
            mailbox.put(["event": "call", "name": given[0], "method": given[1], "arguments": given[2], "number": call])
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            let refused = action.request.url.map { JavaExtensionWebPage.refuses($0, blockedSites: blockedSites) } ?? true
            decisionHandler(refused ? .cancel : .allow)
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
            if let http = response.response as? HTTPURLResponse {
                if JavaExtensionWebPage.isCheck(http) {
                    mailbox.put(["event": "check", "whole": response.isForMainFrame, "url": (response.isForMainFrame ? http.url : webView.url)?.absoluteString ?? ""])
                    decisionHandler(.cancel)
                    return
                }
                if response.isForMainFrame, http.statusCode >= 400 {
                    mailbox.put(["event": "status", "code": http.statusCode, "url": http.url?.absoluteString ?? ""])
                }
            }
            decisionHandler(response.canShowMIMEType ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                     type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) { decisionHandler(.deny) }
        #if canImport(UIKit)
        func webView(_ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                     decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) { decisionHandler(.deny) }
        #endif

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            mailbox.put(["event": "started", "url": webView.url?.absoluteString ?? "about:blank"])
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            arrived()
            let url = webView.url?.absoluteString ?? "about:blank"
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                self?.tell(cookies)
                webView.evaluateJavaScript("document.title") { title, _ in
                    self?.mailbox.put(["event": "finished", "url": url, "title": title as? String ?? ""])
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
        private func failed(_ error: Error) {
            arrived()
            guard ![NSURLErrorCancelled, 102].contains((error as NSError).code) else { return }
            mailbox.put(["event": "failed", "message": error.localizedDescription])
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            arrived()
            mailbox.put(["event": "gone"])
        }

        private func keep(_ cookies: [String], for url: URL) async {
            let store = view.configuration.websiteDataStore.httpCookieStore
            for cookie in cookies.flatMap({ HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": $0], for: url) }) {
                sent.insert(Self.line(cookie)[1])
                await store.setCookie(cookie)
            }
        }

        nonisolated func cookiesDidChange(in store: WKHTTPCookieStore) {
            MainActor.assumeIsolated { store.getAllCookies { [weak self] cookies in self?.tell(cookies) } }
        }

        private func tell(_ cookies: [HTTPCookie]) {
            let new = cookies.map(Self.line).filter { sent.insert($0[1]).inserted }
            if !new.isEmpty { mailbox.put(["event": "cookies", "cookies": new]) }
        }

        private static func line(_ cookie: HTTPCookie) -> [String] {
            let host = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            var parts = ["\(cookie.name)=\(cookie.value)", "Path=\(cookie.path)"]
            if cookie.domain.hasPrefix(".") { parts.append("Domain=\(host)") }
            if let expires = cookie.expiresDate { parts.append("Max-Age=\(max(0, Int(expires.timeIntervalSinceNow)))") }
            if cookie.isSecure { parts.append("Secure") }
            if cookie.isHTTPOnly { parts.append("HttpOnly") }
            return ["https://\(host)\(cookie.path)", parts.joined(separator: "; ")]
        }
    }

    @MainActor private final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?
        init(_ target: WKScriptMessageHandler) { self.target = target }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(controller, didReceive: message)
        }
    }
}
#endif
