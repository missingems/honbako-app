import SwiftUI

struct HonbakoAutomationSettingsView: View {
    @ObservedObject private var service = HonbakoAutomationService.shared
    @ObservedObject private var local = HonbakoLocalMCPServer.shared
    @State private var confirmingKeyReset = false
    @State private var isPreparing = false
    @State private var remote = HonbakoRemoteMCP.availableInBuild
    @State private var localAddress = ""
    @State private var pairingCode = ""
    @State private var askingConsent = false
    @State private var consented: (() -> Void)?
    @State private var confirmingDisconnectAll = false
    @State private var remoteFailure: String?

    var body: some View {
        Form {
            Group {
                if !service.pendingApprovals.isEmpty || !service.handledNotices.isEmpty {
                    approvalsSection
                }

                Section {
                    if HonbakoRemoteMCP.availableInBuild {
                        Picker("Connection", selection: $remote) {
                            Text("Remote").tag(true)
                            Text("Local").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .disabled(isChangingConnection)
                        .accessibilityIdentifier("Honbako.MCP.Mode")
                    }
                    if remote {
                        Toggle(isOn: Binding(get: { service.isEnabled && service.usesManagedRemote },
                            set: { enabled in Task { await setServerEnabled(enabled) } })) {
                            HStack {
                                Text("Remote Access")
                                if isChangingConnection { ProgressView().accessibilityLabel("Connecting") }
                            }
                        }
                        .disabled(isChangingConnection)
                        .accessibilityIdentifier("Honbako.MCP.Enable")
                        if !HonbakoRemoteMCP.availableInBuild {
                            Text("Remote hosting is off in this build. Turn this off, then use a local Mac connection.")
                                .foregroundStyle(.secondary)
                        }
                        if sharesWithOtherDevices {
                            Label("Connected with your other devices", systemImage: "checkmark.circle")
                                .accessibilityIdentifier("Honbako.MCP.Joined")
                        }
                        if service.isEnabled && service.usesManagedRemote && service.pushAvailable && !service.pushAuthorized {
                            Button("Notify Me About Requests", systemImage: "bell.badge") {
                                Task {
                                    await service.enablePushNotifications()
                                    if !service.pushAuthorized, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                        await UIApplication.shared.open(url)
                                    }
                                }
                            }
                            .accessibilityIdentifier("Honbako.MCP.Notify")
                        }
                        if !service.isEnabled, service.remoteSetupAvailable == false {
                            Text(service.remoteSetupMessage ?? String(localized: "Couldn’t reach remote hosting.")).foregroundStyle(.secondary)
                                .accessibilityIdentifier("Honbako.MCP.RemoteStatus")
                            Button("Try Again", systemImage: "arrow.clockwise") {
                                Task { await service.checkRemoteAvailability() }
                            }
                            .disabled(isChangingConnection)
                            .accessibilityIdentifier("Honbako.MCP.Retry")
                        }
                    } else {
                        localConnection
                    }
                    if let error = service.errorMessage ?? (remote ? remoteFailure : nil) { Text(error).foregroundStyle(.secondary) }
                    if let limit = service.limitMessage {
                        Label(limit, systemImage: "hourglass").foregroundStyle(.secondary)
                            .accessibilityIdentifier("Honbako.MCP.Limit")
                    }
                } header: { Text("Connection") } footer: {
                    if remote, local.isOn {
                        Text(String(localized: "Cloud AI apps such as Grok Bot connect from their own servers and can’t reach this iPhone. They need Remote, which turns off hosting on this iPhone.").namingThisDevice)
                    } else if remote, pairedWithMac {
                        Text("Turning this on replaces the connection to your Mac.")
                    } else if remote {
                        Text(service.pushAvailable
                            ? "Works without a Mac. With notifications on, Honbako alerts you when an AI needs your approval."
                            : "Works without a Mac.")
                    } else {
                        Text(localFooter)
                    }
                }

                if !remote && local.isOn {
                    localDetails
                } else {
                    Section {
                        LabeledContent("MCP Server URL") {
                            Text(serverAddress).textSelection(.enabled)
                                .accessibilityIdentifier("Honbako.MCP.URL")
                        }
                        ForEach(HonbakoMCPClientGuide.allCases) { client in
                            NavigationLink {
                                HonbakoMCPClientGuideView(client: client, companionEndpoint: selectedEndpoint)
                            } label: { Text(client.title) }
                            .accessibilityIdentifier("Honbako.MCP.Guide.\(client.rawValue)")
                        }
                    } header: { Text("Connect an AI App") } footer: {
                        if remote {
                            Text("Existing AI connections keep working. To use this address, add a new connection in your AI app.")
                        }
                    }
                }

                if service.isEnabled && service.usesManagedRemote && !service.devices.isEmpty {
                    devicesSection
                }

                Section {
                    permission("Read Library and Sources", key: "LibraryAccess", value: service.libraryAccessAllowed)
                    Toggle("Read Reading History and Progress", isOn: Binding(get: { service.sharesReadingPosition }, set: { service.setSharingReading($0) }))
                        .accessibilityIdentifier("Honbako.MCP.Permission.History")
                    permission("View Manga Pages", key: "PageAccess", value: service.pageAccessAllowed)
                    permission("Change Library", key: "LibraryChanges", value: service.libraryChangesAllowed)
                    if HonbakoSourceScope.externalSourcesEnabled {
                        permission("Manage Sources", key: "SourceChanges", value: service.sourceChangesAllowed)
                    }
                    permission("Annotate Manga Pages", key: "Annotations", value: service.annotationsAllowed)
                    if !remote, local.isOn { permission("Open and Organize Books", key: HonbakoAutomationService.organizingKey, value: service.organizingAllowed) }
                } header: { Text("MCP Permissions") } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if !remote, local.isOn { Text("Open and Organize Books lets an AI open a book, change read marks and tags, and save or remove downloads without asking each time.") }
                        Text(service.isEnabled && service.usesManagedRemote
                            ? "Controls what connected AIs can read and change. These switches apply to all your connected devices. Adding or removing books and changing sources also need your approval on one of them. Private reading is never shared. Requests are handled while Honbako is open."
                            : "Controls what connected AIs can read and change. Adding or removing books and changing sources also need your approval. Private reading is never shared. Requests are handled while Honbako is open.")
                    }
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .navigationTitle("MCP Server")
        .navigationBarTitleDisplayMode(.inline)
        .honbakoAIConsent(isPresented: $askingConsent, remote: remote) { consented?() }
        .confirmationDialog("Disconnect All Devices?", isPresented: $confirmingDisconnectAll, titleVisibility: .visible) {
            Button("Disconnect All Devices", role: .destructive) { Task { await service.disconnectAllDevices() } }
        } message: {
            Text("Every connected device stops sharing with your AI, and every AI connection is removed. You can connect again later.")
        }
        .task {
            if service.isEnabled { remote = service.usesManagedRemote }
            if !service.usesManagedRemote, !service.usesLocalServer { localAddress = service.endpoint }
            await service.checkRemoteAvailability()
        }
    }

    private var sharesWithOtherDevices: Bool {
        service.isEnabled && service.usesManagedRemote && (service.joinedOtherDevices || service.devices.count > 1)
    }

    private var approvalsSection: some View {
        Section("Waiting for Your Approval") {
            ForEach(service.pendingApprovals) { approval in
                NavigationLink { HonbakoAutomationApprovalView(jobID: approval.id) } label: {
                    HonbakoAutomationApprovalLabel(approval: approval)
                }
            }
            ForEach(service.handledNotices) { notice in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(notice.title)
                        Text("Handled on \(notice.deviceName)").font(.footnote).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "checkmark.circle") }
                .accessibilityIdentifier("Honbako.MCP.Handled.\(notice.id)")
            }
        }
    }

    private var devicesSection: some View {
        Section {
            ForEach(service.devices) { device in
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.displayName)
                    if device.thisDevice {
                        Text("This Device").font(.footnote).foregroundStyle(.secondary)
                    } else if let date = device.lastActiveDate {
                        Text("Last active \(date.formatted(.relative(presentation: .named)))").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("Honbako.MCP.Device.\(device.deviceId)")
                .swipeActions {
                    Button(device.thisDevice ? "Turn Off" : "Remove", role: .destructive) {
                        Task { await service.removeDevice(device.deviceId) }
                    }
                }
            }
            Button("Disconnect All Devices", role: .destructive) { confirmingDisconnectAll = true }
                .disabled(isChangingConnection || service.isRemovingDevice)
                .accessibilityIdentifier("Honbako.MCP.DisconnectAll")
        } header: { Text("Devices") } footer: {
            Text("One AI connection covers up to five of your devices. Swipe to remove one. Disconnect All Devices also removes every AI connection.")
        }
    }

    private var localFooter: String {
        if local.isOn { return String(localized: "Honbako answers your AI only while it’s open on this iPhone, and only on this Wi-Fi network.").namingThisDevice }
        if service.isEnabled { return String(localized: "Your current connection pauses while this iPhone hosts, and resumes when you turn hosting off.").namingThisDevice }
        return String(localized: "Hosting gives you an address to paste into an AI app on the same Wi-Fi. Or pair a Mac companion with its IP address and one-time code.")
    }

    private var localStatus: (LocalizedStringKey, String) {
        switch local.phase {
        case .listening where local.addresses.isEmpty: ("Join a Wi-Fi network to connect your AI", "wifi.slash")
        case .listening: ("Ready on Wi-Fi", "checkmark.circle")
        case .starting: ("Starting…", "hourglass")
        case .paused: ("Paused while Honbako is closed", "pause.circle")
        case .failed(let message): ("Couldn’t start: \(message)", "exclamationmark.triangle")
        case .off: ("Off", "circle")
        }
    }

    @ViewBuilder private var localDetails: some View {
        Section {
            LabeledContent("MCP Server URL") {
                Text(local.primaryURL ?? String(localized: "No Wi-Fi address")).textSelection(.enabled).privacySensitive()
                    .accessibilityIdentifier("Honbako.MCP.Local.URL")
            }
            if local.mcpURLs.count > 1 {
                ForEach(local.mcpURLs.dropFirst(), id: \.self) { url in
                    Text(url).font(.footnote).textSelection(.enabled).privacySensitive()
                }
            }
            Button("Copy Address", systemImage: "doc.on.doc") {
                local.copyPrimaryURL()
            }
            .disabled(local.primaryURL == nil)
            .accessibilityIdentifier("Honbako.MCP.Local.Copy")
            if let url = local.primaryURL {
                ShareLink(item: url, subject: Text("Honbako MCP"), preview: SharePreview("Honbako MCP address")) {
                    Label("Share Address", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("Honbako.MCP.Local.Share")
            }
            Button("Reset Address", systemImage: "key", role: .destructive) { confirmingKeyReset = true }
                .accessibilityIdentifier("Honbako.MCP.Local.ResetKey")
            if let last = local.lastRequestAt {
                LabeledContent("Last AI Request") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(last, style: .relative)
                        if let client = local.lastClient { Text(client).font(.footnote) }
                    }
                }
                .accessibilityIdentifier("Honbako.MCP.Local.LastRequest")
            }
        } header: { Text("Connect an AI App") } footer: {
            Text("Paste this address into an AI app on this Wi-Fi, such as Grok Build, Claude Code or Cursor. It includes a private key: anyone with it on this Wi-Fi can use the permissions below. The address can change when you switch networks.")
        }
        .confirmationDialog("Reset Address?", isPresented: $confirmingKeyReset, titleVisibility: .visible) {
            Button("Reset Address", role: .destructive) { local.resetToken() }
        } message: { Text("AI apps using the current address stop working until you give them the new one.") }
    }

    @ViewBuilder private var localConnection: some View {
        Toggle(isOn: Binding(get: { local.isOn }, set: { on in
            if on { askConsent { local.setOn(true) } } else { local.setOn(false) }
        })) {
            HStack {
                Text(String(localized: "Host on This iPhone").namingThisDevice)
                if local.isOn, local.phase == .starting { ProgressView() }
            }
        }
        .disabled(isChangingConnection)
        .accessibilityIdentifier("Honbako.MCP.Local.Host")
        if local.isOn {
            Label(localStatus.0, systemImage: localStatus.1)
                .accessibilityIdentifier("Honbako.MCP.Local.Status")
        }
        if local.isOn {
            EmptyView()
        } else if service.isEnabled && !service.usesManagedRemote {
            Label("Connected", systemImage: "checkmark.circle")
                .accessibilityIdentifier("Honbako.MCP.Local.Connected")
            Button("Disconnect", role: .destructive) { Task { await service.disconnect() } }
                .disabled(isChangingConnection)
                .accessibilityIdentifier("Honbako.Automation.Disconnect")
        } else if service.isEnabled {
            EmptyView()
        } else {
            TextField("Mac IP Address", text: $localAddress)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("Honbako.Automation.Endpoint")
            SecureField("One-Time Pairing Code", text: $pairingCode)
                .textContentType(.oneTimeCode).textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("Honbako.Automation.Code")
            Button {
                askConsent {
                    Task {
                        await service.connect(endpoint: selectedEndpoint, code: pairingCode)
                        if service.isEnabled { pairingCode = "" }
                    }
                }
            } label: {
                if service.isConnecting { ProgressView() } else { Text("Connect") }
            }
            .disabled(localAddress.isEmpty || pairingCode.isEmpty || isChangingConnection)
            .accessibilityIdentifier("Honbako.Automation.Connect")
        }
    }

    private func permission(_ title: LocalizedStringKey, key: String, value: Bool) -> some View {
        Toggle(title, isOn: Binding(get: { value }, set: { service.setPermission(key, enabled: $0) }))
            .accessibilityIdentifier("Honbako.MCP.Permission.\(key)")
    }
    private var pairedWithMac: Bool { service.isEnabled && !service.usesLocalServer && !service.usesManagedRemote }
    private var isChangingConnection: Bool { isPreparing || service.isConnecting || service.isDisconnecting || service.isMovingConnection }
    private var selectedEndpoint: String {
        if service.isEnabled, !service.usesLocalServer, service.usesManagedRemote == remote { return service.endpoint }
        if remote { return HonbakoRemoteMCP.endpoint.absoluteString }
        let input = localAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.contains("://") { return input }
        return input.contains(":") ? "http://\(input)" : "http://\(input):43187"
    }
    private var serverAddress: String {
        if !remote, local.isOn { return local.primaryURL ?? "Join Wi-Fi to get an address" }
        if !remote, localAddress.isEmpty { return "http://<Mac IP>:43187/mcp" }
        guard let endpoint = URL(string: selectedEndpoint) else { return selectedEndpoint }
        let address = HonbakoRemoteMCP.preferredAIConnectionEndpoint(for: endpoint) ?? endpoint
        return address.appendingPathComponent("mcp").absoluteString
    }
    private func setServerEnabled(_ enabled: Bool) async {
        guard !isChangingConnection else { return }
        guard enabled else { await service.disconnect(); return }
        remoteFailure = nil
        if service.hasPausedRemote { local.setOn(false); return }
        isPreparing = true
        defer { isPreparing = false }
        guard await service.checkRemoteAvailability() else { return }
        askConsent {
            Task {
                let hosted = local.isOn
                local.setOn(false)
                if pairedWithMac { await service.disconnect() }
                await service.enableRemoteServer()
                guard hosted, !service.isEnabled else { return }
                remoteFailure = service.errorMessage
                local.setOn(true)
            }
        }
    }
    private func askConsent(then action: @escaping () -> Void) {
        consented = action
        askingConsent = true
    }
}
