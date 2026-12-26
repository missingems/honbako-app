import HonbakoKit
import SwiftUI
import WebKit

private struct SignInButton: View {
    let title: String
    @ObservedObject var model: SettingModel
    let signIn: () -> Void
    @State private var asksToSignOut = false

    var body: some View {
        Button(model.isSignedIn ? NSLocalizedString("signIn.signOut") : title) {
            if model.isSignedIn { asksToSignOut = true } else { signIn() }
        }
        .alert(NSLocalizedString("signIn.signOut"), isPresented: $asksToSignOut) {
            Button(NSLocalizedString("general.cancel"), role: .cancel) {}
            Button(NSLocalizedString("general.ok"), role: .destructive) { model.signOut() }
        } message: { Text(NSLocalizedString("signIn.signOut.message")) }
    }
}

struct PasswordSignInRow: View {
    let title: String
    let byEmail: Bool
    @ObservedObject var model: SettingModel

    private struct Account { var name = "", password = "" }
    @State private var account = Account()
    @State private var isAsking = false
    @State private var isChecking = false
    @State private var wasRefused = false

    var body: some View {
        Group {
            if isChecking {
                ProgressView().accessibilityLabel(title)
            } else {
                SignInButton(title: title, model: model) {
                    account = Account()
                    isAsking = true
                }
            }
        }
        .alert(title, isPresented: $isAsking) {
            TextField(NSLocalizedString(byEmail ? "signIn.email" : "signIn.username"), text: $account.name)
                .keyboardType(byEmail ? .emailAddress : .default)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField(NSLocalizedString("signIn.password"), text: $account.password)
            Button(NSLocalizedString("signIn.title")) { Task { await send() } }
                .disabled(account.name.isEmpty || account.password.isEmpty)
            Button(NSLocalizedString("general.cancel"), role: .cancel) {}
        } message: { Text(NSLocalizedString("signIn.trust")) }
        .alert(NSLocalizedString("signIn.failed.title"), isPresented: $wasRefused) {
            Button(NSLocalizedString("general.ok"), role: .cancel) {}
        } message: { Text(NSLocalizedString("signIn.failed.message")) }
    }

    private func send() async {
        let account = account
        self.account = Account()
        isChecking = true
        defer { isChecking = false }
        let isRight = try? await model.source?.signIn(key: model.setting.key, username: account.name, password: account.password)
        if isRight == true {
            model.signIn(username: account.name, password: account.password)
        } else {
            wasRefused = true
        }
    }
}

struct PageSignInRow: View {
    let title: String
    let url: URL
    @ObservedObject var model: SettingModel

    @State private var asksFirst = false
    @State private var showsPage = false
    @State private var cookies: [String: String] = [:]
    @State private var reloads = 0

    var body: some View {
        SignInButton(title: title, model: model) { asksFirst = true }
            .alert(NSLocalizedString("signIn.web.title"), isPresented: $asksFirst) {
                Button(NSLocalizedString("signIn.title")) {
                    cookies = [:]
                    showsPage = true
                }
                Button(NSLocalizedString("general.cancel"), role: .cancel) {}
            } message: { Text(NSLocalizedString("signIn.web.trust")) }
            .sheet(isPresented: $showsPage) {
                NavigationStack {
                    SignInPage(url: url, siteKey: model.source?.key, reloads: reloads, cookies: $cookies)
                        .navigationTitle(title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { SheetCloseButton { showsPage = false } }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button(NSLocalizedString("general.reload"), systemImage: "arrow.clockwise") { reloads += 1 }
                            }
                        }
                }
                .interactiveDismissDisabled()
                .task(id: cookies) { await offer(cookies) }
            }
    }

    private func offer(_ cookies: [String: String]) async {
        guard !cookies.isEmpty, let source = model.source,
              (try? await source.signIn(key: model.setting.key, cookies: cookies)) == true, !Task.isCancelled else { return }
        model.markSignedIn()
        showsPage = false
    }
}

private struct SignInPage: UIViewRepresentable {
    let url: URL
    let siteKey: String?
    let reloads: Int
    @Binding var cookies: [String: String]

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        if let siteKey { configuration.websiteDataStore = .forSource(key: siteKey) }
        let page = WKWebView(frame: .zero, configuration: configuration)
        context.coordinator.watch(page)
        page.load(URLRequest(url: url))
        return page
    }

    func updateUIView(_ page: WKWebView, context: Context) {
        context.coordinator.report = { cookies = $0 }
        guard context.coordinator.reloads != reloads else { return }
        context.coordinator.reloads = reloads
        page.reload()
    }

    func makeCoordinator() -> Watcher { Watcher(host: url.host()) }

    @MainActor
    final class Watcher: NSObject, WKHTTPCookieStoreObserver, WKNavigationDelegate {
        let host: String?
        var reloads = 0
        var report: ([String: String]) -> Void = { _ in }
        private weak var page: WKWebView?
        private var reading: Task<Void, Never>?

        init(host: String?) { self.host = host }

        func watch(_ page: WKWebView) {
            self.page = page
            page.navigationDelegate = self
            page.configuration.websiteDataStore.httpCookieStore.add(self)
        }

        func cookiesDidChange(in store: WKHTTPCookieStore) { read() }
        func webView(_ page: WKWebView, didFinish navigation: WKNavigation!) { read() }

        private func read() {
            reading?.cancel()
            reading = Task { [weak self] in
                guard let self, let found = await page?.getCookies(for: host), !Task.isCancelled else { return }
                report(found)
            }
        }
    }
}
