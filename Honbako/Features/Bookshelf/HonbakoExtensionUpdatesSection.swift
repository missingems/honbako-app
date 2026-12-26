#if HONBAKO_JAVA_EXTENSIONS
import SwiftUI

@MainActor @Observable final class HonbakoExtensionUpdating {
    let updates = JavaExtensionUpdates.shared
    var reminds = false
    var remindersAreRefused = false
    var failures: [(name: String, message: String)] = []
    var termsPresented = false
    private var awaitingTerms: [JavaExtensionUpdates.Update] = []

    func install(_ wanted: [JavaExtensionUpdates.Update]) {
        guard JavaExtensionPolicy.hasAcceptedTerms() else {
            awaitingTerms = wanted
            termsPresented = true
            return
        }
        Task { failures = await updates.install(wanted) }
    }

    func termsClosed() {
        let wanted = awaitingTerms
        awaitingTerms = []
        if !wanted.isEmpty, JavaExtensionPolicy.hasAcceptedTerms() { install(wanted) }
    }

    func refreshReminds() async {
        let allowed = await NotificationManager.shared.isAuthorized()
        reminds = allowed && updates.wantsReminders
    }

    func setReminds(_ on: Bool) {
        reminds = on
        updates.wantsReminders = on
        Task {
            if on, !(await NotificationManager.shared.requestAuthorization()) {
                reminds = false
                remindersAreRefused = true
            }
            await updates.schedule()
        }
    }
}

struct HonbakoExtensionUpdatesSection: View {
    let updating: HonbakoExtensionUpdating
    @ObservedObject var updates = JavaExtensionUpdates.shared

    var body: some View {
        Section {
            ForEach(updates.updates) { row($0) }
            if updates.updates.count > 1 {
                Button("Update All") { updating.install(updates.updates) }
                    .disabled(!updates.working.isEmpty)
                    .accessibilityIdentifier("Honbako.Extensions.UpdateAll")
            }
            Toggle("Update Reminders", isOn: Binding { updating.reminds } set: { updating.setReminds($0) })
                .accessibilityIdentifier("Honbako.Extensions.UpdateReminders")
        } header: { Text("Updates") }
    }

    private func row(_ update: JavaExtensionUpdates.Update) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: update.iconURL) { $0.resizable().scaledToFit() } placeholder: {
                Image(systemName: "puzzlepiece.extension").foregroundStyle(.secondary)
            }
            .frame(width: 36, height: 36)
            .clipShape(.rect(cornerRadius: 8))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: update.name).lineLimit(1)
                Text(verbatim: "\(update.installedVersion) → \(update.versionName)").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if updates.working.contains(update.packageName) {
                ProgressView()
            } else {
                Button("Update") { updating.install([update]) }.buttonStyle(.bordered)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("Honbako.Extensions.Update.\(update.packageName)")
    }
}

private struct HonbakoExtensionUpdatingHost: ViewModifier {
    @Bindable var updating: HonbakoExtensionUpdating

    func body(content: Content) -> some View {
        content
            .task { await updating.refreshReminds() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                Task { await updating.refreshReminds() }
            }
            .alert("alerts.off.title", isPresented: $updating.remindersAreRefused) {
                Button("general.cancel", role: .cancel) {}
                Button("general.settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                }
            } message: { Text("To be reminded of updates, turn on notifications for Honbako in the Settings app.") }
            .alert("Some Extensions Weren’t Updated",
                   isPresented: Binding { !updating.failures.isEmpty } set: { if !$0 { updating.failures = [] } }) {
                Button("general.ok") {}
            } message: { Text(updating.failures.map { "\($0.name): \($0.message)" }.joined(separator: "\n")) }
            .sheet(isPresented: $updating.termsPresented, onDismiss: updating.termsClosed) {
                HonbakoExtensionTermsView {
                    JavaExtensionPolicy.acceptTerms()
                    updating.termsPresented = false
                }
            }
    }
}

extension View {
    func honbakoExtensionUpdating(_ updating: HonbakoExtensionUpdating) -> some View {
        modifier(HonbakoExtensionUpdatingHost(updating: updating))
    }
}
#endif
