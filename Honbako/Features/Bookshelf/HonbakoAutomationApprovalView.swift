import SwiftUI

struct HonbakoAutomationApprovalView: View {
    let jobID: String
    @ObservedObject private var service = HonbakoAutomationService.shared
    @Environment(\.dismiss) private var dismiss
    @State private var last: HonbakoAutomationModels.Approval?
    private var waiting: HonbakoAutomationModels.Approval? { service.pendingApprovals.first { $0.id == jobID } }
    private var approval: HonbakoAutomationModels.Approval? {
        Self.shown(waiting: waiting, last: last,
            hasNotice: service.failedApprovals[jobID] != nil || service.handledNotice(for: jobID) != nil)
    }

    static func shown(waiting: HonbakoAutomationModels.Approval?, last: HonbakoAutomationModels.Approval?,
        hasNotice: Bool) -> HonbakoAutomationModels.Approval? {
        waiting ?? (hasNotice ? nil : last)
    }

    private var deviceExtensionsNote: LocalizedStringKey {
        "Only this change will be applied. Repository extensions run on this device. Approve only repositories and extensions you trust. Removing a source can prevent its books from opening."
    }

    var body: some View {
        List {
            Group {
                if let approval {
                    Section {
                        if approval.isSourceChange {
                            Text(approval.title).font(.headline)
                            Text(approval.items.first?.title ?? String(localized: "Source change"))
                            if let detail = approval.detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                        }
                        ForEach(Array((approval.isSourceChange ? [] : approval.items).enumerated()), id: \.offset) { _, item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(.headline)
                                Text(service.sourceName(for: item.sourceId)).foregroundStyle(.secondary)
                            }
                        }
                    } header: { Text(approval.isSourceChange ? "Source Change Requested By Your AI"
                        : approval.isRemoval ? "Books Your AI Asked to Remove" : "Books Requested By Your AI") }
                    footer: {
                        Text(approval.isSourceChange
                            ? approval.sourceTarget.map({ $0.server == nil }) == true
                                ? deviceExtensionsNote
                                : "Only this change will be applied. Repository extensions run on the selected Suwayomi server. Approve only repositories and extensions you trust. Removing a source can prevent its books from opening."
                            : approval.isRemoval
                            ? "These books will be removed from your library, along with their downloads. Your reading history is kept, and you can add them again later."
                            : "These books will be saved from connections already in Honbako. Books already in your library will be kept once.")
                    }

                    Section {
                        Button(role: approval.isRemoval ? .destructive : nil) {
                            service.approve(jobID: jobID)
                        } label: {
                            if service.approvingJobID == jobID { ProgressView().frame(maxWidth: .infinity) }
                            else { Text(approval.isSourceChange ? "Approve Source Change" : approval.isRemoval ? "Remove Books" : "Approve and Add Books") }
                        }
                        .disabled(waiting == nil || service.approvingJobID != nil || !service.isEnabled)
                        .accessibilityIdentifier("Honbako.Automation.Approve.\(jobID)")
                        Button("Reject Request", role: .destructive) {
                            Task { await service.reject(jobID: jobID) }
                        }
                        .disabled(waiting == nil || service.approvingJobID != nil)
                        .accessibilityIdentifier("Honbako.Automation.Reject.\(jobID)")
                    }
                } else if let failure = service.failedApprovals[jobID] {
                    ContentUnavailableView("Couldn’t Finish", systemImage: "exclamationmark.triangle",
                        description: Text(failure))
                } else if let handled = service.handledNotice(for: jobID) {
                    ContentUnavailableView("Handled on \(handled.deviceName)", systemImage: "checkmark.circle",
                        description: Text("Another of your devices already answered this request."))
                } else {
                    ContentUnavailableView("Request Finished", systemImage: "checkmark.circle",
                        description: Text("This request is no longer waiting for approval."))
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .navigationTitle(approval?.isSourceChange == true ? "Review Source Change" : approval?.isRemoval == true ? "Review Removal" : "Review Books")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: waiting?.id, initial: true) { if let waiting { last = waiting } }
        .onChange(of: waiting == nil) {
            if waiting == nil, service.handledNotice(for: jobID) == nil, service.failedApprovals[jobID] == nil { dismiss() }
        }
    }
}

struct HonbakoAutomationApprovalLabel: View {
    let approval: HonbakoAutomationModels.Approval

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(approval.title)
                Text(approval.isSourceChange ? "Source change requested by your AI" : "Requested by your AI")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: approval.isSourceChange ? "externaldrive" : approval.isRemoval ? "trash" : "books.vertical")
                .foregroundStyle(.tint)
        }
        .accessibilityIdentifier("Honbako.Automation.Pending.\(approval.id)")
    }
}

struct HonbakoAutomationApprovalSheet: View {
    let jobID: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HonbakoAutomationApprovalView(jobID: jobID)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Not Now") { dismiss() }
                            .accessibilityIdentifier("Honbako.Automation.NotNow")
                    }
                }
        }
        .honbakoTint()
    }
}
