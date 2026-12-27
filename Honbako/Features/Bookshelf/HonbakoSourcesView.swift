import SwiftUI

struct HonbakoSourcesView: View {
    enum Page: Hashable {
        case approval(String)
        case reading, sources, extensions, server, files, iCloud, widgets, automation, data, about
    }

    var isUnderTabs = false
    var showSidebar: (() -> Void)?
    @State private var chosen: Page?
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var narrowColumn = NavigationSplitViewColumn.sidebar
    @State private var isSnug = false
    @State private var hasRoomForTwo = true
    @State private var proPresented = false
    @Environment(\.horizontalSizeClass) private var widthClass
    @ObservedObject private var pro = HonbakoProStore.shared
    @ObservedObject private var automation = HonbakoAutomationService.shared
    #if HONBAKO_JAVA_EXTENSIONS
    @ObservedObject private var extensionUpdates = JavaExtensionUpdates.shared
    #endif

    private var isWide: Bool { widthClass == .regular && (hasRoomForTwo || !isPad) }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var page: Page { chosen ?? .reading }

    var body: some View {
        Group {
            if isWide, isPad { besideEachOther } else if isPad, widthClass == .regular { oneAfterTheOther } else { split }
        }
            .onGeometryChange(for: Bool.self) { $0.size.width < 760 } action: { isSnug = $0 }
            .onGeometryChange(for: Bool.self) { $0.size.width >= HonbakoPadSidebarWidth + 280 } action: { hasRoomForTwo = $0 }
            .background { HonbakoPaperBackground().ignoresSafeArea() }
            .sheet(isPresented: $proPresented) { HonbakoProView(feature: nil) }
            .onChange(of: automation.pendingApprovals.map(\.id)) { _, waiting in
                if isWide, case .approval(let id) = chosen, !waiting.contains(id) { chosen = nil }
            }
            .honbakoTint()
    }

    private var besideEachOther: some View {
        HStack(spacing: 0) {
            list
            NavigationStack { detail }.id(page)
                .honbakoReadableWidth()
                .environment(\.honbakoPageTitlePlace, isUnderTabs ? .inPage : .centred)
        }
        .overlay(alignment: .topLeading) {
            if isUnderTabs, let showSidebar { HonbakoShowSidebarButton(show: showSidebar).standingAlone() }
        }
    }

    private var oneAfterTheOther: some View {
        NavigationStack(path: Binding(get: { chosen.map { [$0] } ?? [] }, set: { chosen = $0.last })) {
            list
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: Page.self) { detail(of: $0) }
        }
    }

    private var split: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $narrowColumn) {
            list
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

    @ViewBuilder private var list: some View {
        let places = List(selection: Binding(get: { isWide ? page : chosen }, set: { chosen = $0 })) { places }
        if isWide, isPad {
            places.modifier(HonbakoPadSidebar(title: "Settings", isUnderTabs: isUnderTabs) { EmptyView() }).background { HonbakoPaperBackground().ignoresSafeArea() }
        } else if isWide {
            places
                .listStyle(.sidebar)
                .listSectionSpacing(.compact)
                .scrollContentBackground(.hidden)
                .background {
                    HonbakoPaperBackground().overlay(Color.primary.opacity(0.04))
                        .overlay(alignment: .trailing) { Color.primary.opacity(0.1).frame(width: 1) }
                        .ignoresSafeArea()
                }
        } else {
            places
                .listStyle(.insetGrouped)
                .honbakoPaperListBackground()
        }
    }

    @ViewBuilder private func rowBackground(isChosen: Bool = false) -> some View {
        if !isWide {
            HonbakoPaperBackground(surface: .card)
        } else if isPad {
            HonbakoPadSidebarMark(isShown: isChosen)
        } else if isChosen {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.tint).opacity(0.16)
        } else {
            Color.clear
        }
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
                    .lineLimit(isWide && (isPad || !isSnug) ? 1 : nil).minimumScaleFactor(0.7)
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
            place(.files) { Label("Imported Files", systemImage: "folder") }
                .accessibilityIdentifier("Honbako.Settings.ImportedFiles")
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
            .listRowBackground(rowBackground())
            .listRowSeparator(isWide ? .hidden : .automatic)
            place(.data) { Label("Your Data", systemImage: "hand.raised") }
                .accessibilityIdentifier("Honbako.Settings.YourData")
            place(.about) { Label("About", systemImage: "info.circle") }
                .accessibilityIdentifier("Honbako.Settings.About")
        }
    }

    private func place(_ place: Page, @ViewBuilder label: () -> some View) -> some View {
        Group {
            if isWide, isPad {
                label().tag(place).accessibilityAddTraits(.isButton)
            } else {
                NavigationLink(value: place, label: label)
            }
        }
        .listRowBackground(rowBackground(isChosen: page == place))
        .listRowSeparator(isWide ? .hidden : .automatic)
    }

    private var detail: some View { detail(of: page) }

    @ViewBuilder private func detail(of page: Page) -> some View {
        switch page {
        case .approval(let id): HonbakoAutomationApprovalView(jobID: id)
        case .reading: HonbakoReadingSettingsView()
        case .sources: HonbakoSearchSourcesView()
        case .extensions:
            #if HONBAKO_EXTERNAL_SOURCES
            HonbakoExtensionsView()
            #endif
        case .server: HonbakoPersonalServerView()
        case .files: HonbakoImportedFilesView()
        case .iCloud: HonbakoCloudSyncView()
        case .widgets: HonbakoWidgetsSettingsView()
        case .automation: HonbakoAutomationSettingsView()
        case .data: HonbakoYourDataView()
        case .about: HonbakoAboutView()
        }
    }
}
