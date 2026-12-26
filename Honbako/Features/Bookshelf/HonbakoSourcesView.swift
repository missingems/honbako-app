import SwiftUI

struct HonbakoSourcesView: View {
    enum Page: Hashable {
        case approval(String)
        case reading, sources, extensions, server, iCloud, widgets, automation, about
    }

    @State private var chosen: Page?
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var narrowColumn = NavigationSplitViewColumn.sidebar
    @State private var isSnug = false
    @State private var proPresented = false
    @Environment(\.horizontalSizeClass) private var widthClass
    @ObservedObject private var pro = HonbakoProStore.shared
    @ObservedObject private var automation = HonbakoAutomationService.shared
    #if HONBAKO_JAVA_EXTENSIONS
    @ObservedObject private var extensionUpdates = JavaExtensionUpdates.shared
    #endif

    private var isWide: Bool { widthClass == .regular }
    private var page: Page { chosen ?? .reading }

    var body: some View {
        split
            .onGeometryChange(for: Bool.self) { $0.size.width < 760 } action: { isSnug = $0 }
            .background { HonbakoPaperBackground().ignoresSafeArea() }
        .sheet(isPresented: $proPresented) { HonbakoProView(feature: nil) }
        .onChange(of: automation.pendingApprovals.map(\.id)) { _, waiting in
            if isWide, case .approval(let id) = chosen, !waiting.contains(id) { chosen = nil }
        }
        .honbakoTint()
    }

    private var split: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $narrowColumn) {
            List(selection: Binding(get: { isWide ? page : chosen }, set: { chosen = $0 })) { places }
                .listStyle(.insetGrouped)
                .honbakoPaperListBackground()
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: 240, ideal: isSnug ? 250 : 310, max: isSnug ? 250 : 340)
        } detail: {
            NavigationStack { detail }.id(page)
                .navigationSplitViewColumnWidth(min: 340, ideal: isSnug ? 400 : 560)
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder private var places: some View {
        if !automation.pendingApprovals.isEmpty {
            Section {
                ForEach(automation.pendingApprovals) { approval in
                    place(.approval(approval.id)) { HonbakoAutomationApprovalLabel(approval: approval) }
                }
            } header: { Text("Waiting for Your Approval") }
            footer: { Text("Nothing changes until you approve.") }
        }
        Section {
            place(.reading) {
                Label("Appearance and Reading", systemImage: "textformat.size")
                    .lineLimit(isWide && !isSnug ? 1 : nil).minimumScaleFactor(0.8)
            }
            .accessibilityIdentifier("Honbako.Settings.Reading")
        }
        Section {
            place(.sources) { Label("Search Sources", systemImage: "magnifyingglass") }
                .accessibilityIdentifier("Honbako.Settings.SearchSources")
            #if HONBAKO_EXTERNAL_SOURCES
            if HonbakoExtensionsHelp.Runtime.current == .device {
                place(.extensions) {
                    LabeledContent {
                        #if HONBAKO_JAVA_EXTENSIONS
                        if !extensionUpdates.updates.isEmpty { Text(extensionUpdates.updates.count, format: .number) }
                        #endif
                    } label: { Label("Extensions", systemImage: "puzzlepiece.extension") }
                }
                .accessibilityIdentifier("Honbako.Settings.DeviceExtensions")
            }
            #endif
            place(.server) { Label("Personal Server", systemImage: "externaldrive") }
        }
        Section {
            place(.iCloud) { Label("iCloud Sync", systemImage: "icloud") }
            place(.widgets) { Label("Widgets", systemImage: "widget.small") }
                .accessibilityIdentifier("Honbako.Settings.Widgets")
            place(.automation) {
                LabeledContent {
                    if automation.pendingApprovals.isEmpty {
                        Text(automation.isEnabled ? "On" : "Off")
                    } else {
                        Text(automation.pendingApprovals.count, format: .number)
                    }
                } label: { Label("MCP Server", systemImage: "point.3.connected.trianglepath.dotted") }
            }
            .accessibilityIdentifier("Honbako.Automation")
        }
        Section {
            Button { proPresented = true } label: {
                Label(pro.hasActiveSubscription ? "Manage Subscription" : "Honbako Pro", systemImage: "star.circle")
            }
            .listRowBackground(HonbakoPaperBackground(surface: .card))
            place(.about) { Label("About", systemImage: "info.circle") }
                .accessibilityIdentifier("Honbako.Settings.About")
        }
    }

    private func place(_ place: Page, @ViewBuilder label: () -> some View) -> some View {
        NavigationLink(value: place, label: label)
            .listRowBackground(ZStack {
                HonbakoPaperBackground(surface: .card)
                if isWide, page == place { Rectangle().fill(.tint).opacity(0.16) }
            })
    }

    @ViewBuilder private var detail: some View {
        switch page {
        case .approval(let id): HonbakoAutomationApprovalView(jobID: id)
        case .reading: HonbakoReadingSettingsView()
        case .sources: HonbakoSearchSourcesView()
        case .extensions:
            #if HONBAKO_EXTERNAL_SOURCES
            HonbakoExtensionsView()
            #endif
        case .server: HonbakoPersonalServerView()
        case .iCloud: HonbakoCloudSyncView()
        case .widgets: HonbakoWidgetsSettingsView()
        case .automation: HonbakoAutomationSettingsView()
        case .about: HonbakoAboutView()
        }
    }
}
