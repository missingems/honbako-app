import SwiftUI

struct HonbakoInboxView: View {
    var isShowing = true
    var showSidebar: (() -> Void)?
    let openBook: (MangaIdentifier) -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPresented
    @ObservedObject private var inbox = HonbakoInbox.shared
    @ObservedObject private var automation = HonbakoAutomationService.shared
    #if HONBAKO_JAVA_EXTENSIONS
    @ObservedObject private var extensionUpdates = JavaExtensionUpdates.shared
    #endif
    @State private var unseenOnOpen: Set<String> = []
    @State private var clearConfirmation = false

    var body: some View {
        NavigationStack {
            List {
                Group {
                    #if HONBAKO_EXTERNAL_SOURCES
                    if inbox.needsSourceSetup {
                        Section {
                            NavigationLink { HonbakoExtensionsView() } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Add an Extension Repository")
                                        Text("Search finds manga through extensions. Paste a repository link you trust; links usually end in index.min.json, index.pb or repo.json.")
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                } icon: { Image(systemName: "puzzlepiece.extension").foregroundStyle(.tint) }
                            }
                            .accessibilityIdentifier("Honbako.Inbox.SourceSetup")
                        } header: { Text("Get Started") }
                    }
                    #endif

                    #if HONBAKO_JAVA_EXTENSIONS
                    if !extensionUpdates.updates.isEmpty {
                        Section {
                            NavigationLink { HonbakoExtensionsView() } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Extension Updates")
                                        Text(verbatim: JavaExtensionUpdates.summary(of: extensionUpdates.updates))
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                } icon: { Image(systemName: "puzzlepiece.extension").foregroundStyle(.tint) }
                            }
                            .accessibilityIdentifier("Honbako.Inbox.ExtensionUpdates")
                        }
                    }
                    #endif

                    if !automation.pendingApprovals.isEmpty {
                        Section {
                            ForEach(automation.pendingApprovals) { approval in
                                NavigationLink { HonbakoAutomationApprovalView(jobID: approval.id) } label: {
                                    HonbakoAutomationApprovalLabel(approval: approval)
                                }
                            }
                        } header: { Text("Waiting for Your Approval") }
                        footer: { Text("Nothing changes until you approve.") }
                    }

                    if !inbox.entries.isEmpty {
                        Section {
                            ForEach(inbox.entries) { entry in
                                row(entry)
                            }
                        } header: { Text("Recent") }
                    }
                }
                .honbakoPaperRows()
            }
            .honbakoPaperListBackground()
            .overlay {
                if inbox.entries.isEmpty && automation.pendingApprovals.isEmpty && !inbox.needsSourceSetup && !hasExtensionUpdates {
                    ContentUnavailableView("No Notifications", systemImage: "bell",
                        description: Text("New chapters, books added on your other devices and MCP requests appear here."))
                }
            }
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isPresented {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCloseButton { dismiss() }
                    }
                }
                if let showSidebar {
                    ToolbarItem(placement: .topBarLeading) { HonbakoShowSidebarButton(show: showSidebar) }
                }
                if !inbox.entries.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Clear All", systemImage: "trash") { clearConfirmation = true }
                            .accessibilityIdentifier("Honbako.Inbox.Clear")
                    }
                }
            }
            .confirmationDialog("Clear all notifications?", isPresented: $clearConfirmation, titleVisibility: .visible) {
                Button("Clear All", role: .destructive) { inbox.clear() }
            }
        }
        .honbakoReadableWidth()
        .honbakoTint()
        .task(id: isShowing) {
            guard isShowing else { return }
            unseenOnOpen = Set(inbox.entries.filter(inbox.isUnseen).map(\.id))
            inbox.markSeen()
            #if HONBAKO_JAVA_EXTENSIONS
            extensionUpdates.markSeen()
            #endif
            await inbox.refreshSourceSetup()
        }
    }

    private var hasExtensionUpdates: Bool {
        #if HONBAKO_JAVA_EXTENSIONS
        !extensionUpdates.updates.isEmpty
        #else
        false
        #endif
    }

    @ViewBuilder private func row(_ entry: HonbakoInboxEntry) -> some View {
        let label = Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).lineLimit(2)
                Text(summary(entry)).font(.subheadline).foregroundStyle(.secondary)
                Text(entry.date.formatted(.relative(presentation: .named))).font(.footnote).foregroundStyle(.tertiary)
            }
        } icon: {
            Image(systemName: symbol(entry)).foregroundStyle(.tint)
                .overlay(alignment: .topTrailing) {
                    if unseenOnOpen.contains(entry.id) {
                        Circle().fill(.blue).frame(width: 8, height: 8).offset(x: 4, y: -4)
                            .accessibilityLabel(Text("New"))
                    }
                }
        }
        if let id = entry.mangaIdentifier {
            Button { if openBook(id) { dismiss() } } label: { label }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("Honbako.Inbox.Entry.\(entry.id)")
        } else {
            label.accessibilityIdentifier("Honbako.Inbox.Entry.\(entry.id)")
        }
    }

    private func symbol(_ entry: HonbakoInboxEntry) -> String {
        switch entry.kind {
        case .newChapters: "sparkles"
        case .newBook: "books.vertical"
        case .sourceChange: "puzzlepiece.extension"
        }
    }

    private func summary(_ entry: HonbakoInboxEntry) -> String {
        switch entry.kind {
        case .newChapters:
            entry.chapterKeys.count == 1 ? String(localized: "1 new chapter")
                : String(localized: "\(entry.chapterKeys.count) new chapters")
        case .newBook:
            String(localized: "Added to your library")
        case .sourceChange:
            switch entry.action {
            case "install": String(localized: "Extension installed")
            case "remove": String(localized: "Source removed")
            case "enable": String(localized: "Source turned on")
            case "disable": String(localized: "Source turned off")
            case "add_repository": String(localized: "Repository added")
            case "remove_repository": String(localized: "Repository removed")
            default: String(localized: "Repositories refreshed")
            }
        }
    }
}
