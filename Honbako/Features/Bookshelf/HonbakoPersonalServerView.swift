import SwiftUI

struct HonbakoPersonalServerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var found: ServerSetup.Found?
    @State private var method = ServerSetup.SignInMethod.password
    @State private var username = ""
    @State private var secret = ""
    @State private var problem: String?
    @State private var showsPage = false
    @State private var work: Task<Void, Never>?
    @FocusState private var focus: Field?
    @State private var servers: [SourceList.Entry] = []

    private enum Field { case address, username, secret }

    var body: some View {
        List {
            Group {
                if !servers.isEmpty {
                    Section("Servers") {
                        ForEach(servers, id: \.key) { server in
                            NavigationLink { HonbakoSourceReconnectView(sourceID: server.key, isPushed: true) } label: {
                                HStack(spacing: 12) {
                                    SourceBadge(source: server.key, picture: server.picture, side: 28).accessibilityHidden(true)
                                    Text(verbatim: server.name)
                                }
                            }
                            .accessibilityIdentifier("Honbako.Server.\(server.key)")
                        }
                    }
                }
                Section {
                    TextField(NSLocalizedString("server.address"), text: $address, prompt: Text(verbatim: "192.168.1.20:25600"))
                        .font(.title3)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .typedExactly()
                        .focused($focus, equals: .address)
                        .submitLabel(.go)
                        .onSubmit(connect)
                        .accessibilityIdentifier("Honbako.Server.Address")
                } footer: {
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    } else if found == nil {
                        Text("Works with Komga, Kavita and Suwayomi.").honbakoPaperInk()
                    }
                }
                if let found { signIn(to: found) }
                Section { button }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            .honbakoPaperRows()
            extensions
        }
        .honbakoPaperListBackground()
        .disabled(work != nil)
        .honbakoPageTitle(Text("Personal Server"))
        .sheet(isPresented: $showsPage) {
            if case .browser(let page) = method {
                OIDCLoginView(loginURL: page) { add(with: .browser($0)) }.interactiveDismissDisabled()
            }
        }
        .task {
            await reload()
            if servers.isEmpty, address.isEmpty { focus = .address }
        }
        .onReceive(NotificationCenter.default.publisher(for: .sourcesChanged)) { _ in Task { await reload() } }
        .onDisappear { work?.cancel(); work = nil }
        .onChange(of: address) { forget() }
    }

    @ViewBuilder private func signIn(to found: ServerSetup.Found) -> some View {
        if case .signIn(let methods) = found.welcome {
            Section {
                if methods.count > 1 {
                    Picker(NSLocalizedString("signIn.method"), selection: $method) {
                        ForEach(methods, id: \.self) { Text($0.title) }
                    }
                    .onChange(of: method) { (username, secret) = ("", "") }
                }
                switch method {
                case .password:
                    TextField(NSLocalizedString(found.setup.usesEmail ? "signIn.email" : "signIn.username"), text: $username)
                        .keyboardType(found.setup.usesEmail ? .emailAddress : .default)
                        .textContentType(.username)
                        .typedExactly()
                        .focused($focus, equals: .username)
                        .submitLabel(.next)
                        .onSubmit { focus = .secret }
                        .accessibilityIdentifier("Honbako.Server.Username")
                    secretField("signIn.password").textContentType(.password)
                case .apiKey:
                    secretField("signIn.apiKey")
                case .browser:
                    EmptyView()
                }
            } header: {
                HStack(spacing: 10) {
                    Image(found.setup.icon).resizable().scaledToFit()
                        .frame(width: 28, height: 28).clipShape(.rect(cornerRadius: 6.5)).accessibilityHidden(true)
                    Text(verbatim: found.setup.name).font(.headline).honbakoPaperInk()
                }
                .textCase(nil)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("Honbako.Server.Kind")
            } footer: {
                if found.server.url.scheme == "http" {
                    Text(NSLocalizedString("server.notEncrypted")).honbakoPaperInk()
                }
            }
        }
    }

    private func secretField(_ title: String) -> some View {
        SecureField(NSLocalizedString(title), text: $secret)
            .focused($focus, equals: .secret)
            .submitLabel(.go)
            .onSubmit(connect)
            .accessibilityIdentifier("Honbako.Server.Secret")
    }

    private var button: some View {
        Button(action: connect) {
            Group {
                if work != nil { ProgressView() } else { Text(found == nil ? "Connect" : "Sign In") }
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .disabled(!canGoOn)
        .accessibilityLabel(found == nil ? "Connect" : "Sign In")
        .accessibilityIdentifier("Honbako.Server.Connect")
    }

    @ViewBuilder private var extensions: some View {
        #if HONBAKO_EXTERNAL_SOURCES
        if HonbakoExtensionsHelp.Runtime.current != .device {
            Section {
                NavigationLink { HonbakoExtensionsView() } label: { Label("Extensions", systemImage: "puzzlepiece.extension") }
                    .accessibilityIdentifier("Honbako.Settings.Extensions")
            } header: { Text("Suwayomi Extensions") } footer: { Text("Add extension repositories and install their extensions.") }
            .honbakoPaperRows()
        }
        #endif
    }

    private func reload() async {
        servers = await SourceList.shared.entries(withExtensions: false).filter { OwnServer(source: $0.key) != nil }
    }

    private var canGoOn: Bool {
        guard found != nil else { return !address.allSatisfy(\.isWhitespace) }
        return switch method {
        case .password: !username.isEmpty && !secret.isEmpty
        case .apiKey: !secret.isEmpty
        case .browser: true
        }
    }

    private func forget() {
        (found, problem, username, secret) = (nil, nil, "", "")
    }

    private func connect() {
        guard work == nil, canGoOn else { return }
        guard found != nil else { return look() }
        switch method {
        case .password: add(with: .password(username: username, secret))
        case .apiKey: add(with: .apiKey(secret))
        case .browser: showsPage = true
        }
    }

    private func look() {
        let typed = address
        run {
            guard let server = await ServerSetup.find(at: typed) else { return NSLocalizedString("server.problem.noAnswer") }
            guard !Task.isCancelled else { return nil }
            if await isConnected(server) { return NSLocalizedString("server.address.taken") }
            guard case .signIn(let methods) = server.welcome else { return await finish(server, with: .none) }
            found = server
            method = methods.first ?? .password
            focus = method == .password ? .username : .secret
            return nil
        }
    }

    private func add(with credentials: ServerSetup.Credentials) {
        guard let found else { return }
        run { await finish(found, with: credentials) }
    }

    private func finish(_ found: ServerSetup.Found, with credentials: ServerSetup.Credentials) async -> String? {
        let names = Set(await SourceList.shared.entries(withExtensions: false).map(\.name))
        guard await found.setup.add(Self.name(for: found.setup.name, besides: names), found.server.url, credentials) else {
            return NSLocalizedString(found.welcome == .open ? "server.problem.noAnswer" : "server.problem.signIn")
        }
        dismiss()
        return nil
    }

    private func isConnected(_ found: ServerSetup.Found) async -> Bool {
        await SourceList.shared.entries(withExtensions: false).map(\.key)
            .filter { $0.hasPrefix(found.setup.keyPrefix + ".") }
            .contains { UserDefaults.standard.string(forKey: $0 + ".server").flatMap(ServerAddress.init) == found.server }
    }

    static func name(for kind: String, besides taken: Set<String>) -> String {
        guard taken.contains(kind) else { return kind }
        return sequence(first: 2) { $0 + 1 }.lazy.map { "\(kind) \($0)" }.first { !taken.contains($0) } ?? kind
    }

    private func run(_ request: @escaping @MainActor () async -> String?) {
        (focus, problem) = (nil, nil)
        work = Task {
            let outcome = await request()
            guard !Task.isCancelled else { return }
            work = nil
            problem = outcome
        }
    }
}

private extension View {
    func typedExactly() -> some View { textInputAutocapitalization(.never).autocorrectionDisabled() }
}
