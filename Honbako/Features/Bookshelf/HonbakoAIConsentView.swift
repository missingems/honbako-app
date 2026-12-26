import SwiftUI

struct HonbakoAIConsentView: View {
    var remote = false
    @State var choices: [String: Bool]
    let connect: ([String: Bool]) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section("Your AI Can Read") {
                        choice("Read Library and Sources", "libraryRead")
                        choice("Read Reading History and Progress", "readingRead")
                        choice("View Manga Pages", "pageRead")
                    }
                    Section {
                        choice("Change Library", "libraryWrite")
                        if HonbakoSourceScope.externalSourcesEnabled { choice("Manage Sources", "sourcesWrite") }
                        choice("Annotate Manga Pages", "annotationsWrite")
                        if !remote { choice("Open and Organize Books", "readingWrite") }
                    } header: { Text("Your AI Can Change") } footer: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Adding or removing books and changing sources also need your approval each time.")
                            if !remote { Text("Open and Organize Books lets an AI open a book, change read marks and tags, and save or remove downloads without asking each time.") }
                            if remote {
                                Text("Remote MCP is shared by your other devices signed in to the same Apple Account. These choices apply to all of them.")
                            }
                            Text("What an AI such as ChatGPT, Claude or Grok receives is handled under its provider’s own privacy policy. Private reading is never shared. You can change these choices later in MCP Permissions.")
                        }
                    }
                }
                .honbakoPaperRows()
            }
            .honbakoPaperListBackground()
            .navigationTitle("Share with Your AI?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Connect") { connect(choices); dismiss() }
                        .accessibilityIdentifier("Honbako.MCP.Consent.Connect")
                }
            }
        }
        .honbakoTint()
    }

    private func choice(_ title: LocalizedStringKey, _ field: String) -> some View {
        Toggle(title, isOn: Binding(get: { choices[field] ?? false }, set: { choices[field] = $0 }))
            .accessibilityIdentifier("Honbako.MCP.Consent.\(field)")
    }
}

extension View {
    func honbakoAIConsent(isPresented: Binding<Bool>, remote: Bool = false, onContinue: @escaping () -> Void) -> some View {
        modifier(HonbakoAIConsent(isPresented: isPresented, remote: remote, onContinue: onContinue))
    }
}

private struct HonbakoAIConsent: ViewModifier {
    @Binding var isPresented: Bool
    let remote: Bool
    let onContinue: () -> Void
    @State private var agreed = false

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented, onDismiss: {
            guard agreed else { return }
            agreed = false
            onContinue()
        }) {
            HonbakoAIConsentView(remote: remote, choices: HonbakoAutomationService.shared.localPermissions) { choices in
                HonbakoAutomationService.shared.choosePermissions(choices)
                agreed = true
            }
        }
    }
}
