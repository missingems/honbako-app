import SwiftUI
import WebKit

struct OIDCLoginView: View {
    nonisolated static let returnURL = "honbako://oidc-auth"

    nonisolated static func isReturn(_ url: URL?) -> Bool {
        guard let scheme = url?.scheme?.lowercased() else { return false }
        return scheme == "honbako" || scheme == "aidoku"
    }

    let loginURL: URL
    let cookieHandler: ([HTTPCookie]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var host: String?
    @State private var finished = false

    var body: some View {
        NavigationStack {
            OIDCWebPage(url: loginURL, host: $host, didReceiveCookies: complete)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(host ?? loginURL.host() ?? "")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCloseButton {
                            finished = true
                            dismiss()
                        }
                    }
                }
        }
    }

    private func complete(_ cookies: [HTTPCookie]) {
        guard !finished else { return }
        finished = true
        cookieHandler(cookies)
        dismiss()
    }
}

private struct OIDCWebPage: UIViewRepresentable {
    let url: URL
    @Binding var host: String?
    let didReceiveCookies: ([HTTPCookie]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(host: $host, didReceiveCookies: didReceiveCookies)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.host = $host
        context.coordinator.didReceiveCookies = didReceiveCookies
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.isActive = false
        webView.navigationDelegate = nil
        webView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var host: Binding<String?>
        var didReceiveCookies: ([HTTPCookie]) -> Void
        var isActive = true
        private var intercepted = false

        init(host: Binding<String?>, didReceiveCookies: @escaping ([HTTPCookie]) -> Void) {
            self.host = host
            self.didReceiveCookies = didReceiveCookies
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard OIDCLoginView.isReturn(navigationAction.request.url) else {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            guard isActive, !intercepted else { return }
            intercepted = true
            let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
            Task { @MainActor in
                let cookies = await cookieStore.allCookies()
                if isActive { didReceiveCookies(cookies) }
            }
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            host.wrappedValue = webView.url?.host()
        }
    }
}
