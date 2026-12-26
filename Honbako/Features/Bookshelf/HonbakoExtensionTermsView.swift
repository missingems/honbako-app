#if HONBAKO_JAVA_EXTENSIONS
import SwiftUI

struct HonbakoExtensionTermsView: View {
    var agree: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        point("checkmark.shield", "Honbako.ExtensionTerms.Rights")
                        point("person.crop.circle.badge.exclamationmark", "Honbako.ExtensionTerms.Responsibility")
                        point("iphone", "Extensions are small programs from the repositories you add. They run on this device, inside Honbako, and connect to the sites they support.")
                        point("lock", "Don’t use extensions to get around paywalls or access controls, or to break the law or a site’s terms.")
                        point("xmark.octagon", "Honbako can stop an extension or a site from working in the app, for example at a rights holder’s request.")
                    } header: { Text("What You Agree To") }
                    footer: { Text("Honbako.ExtensionTerms.Footer") }
                    Section("Full Terms") {
                        Link(destination: JavaExtensionPolicy.termsURL) { Label("Terms of Use", systemImage: "doc.text") }
                        Link(destination: JavaExtensionPolicy.copyrightURL) { Label("Copyright Policy", systemImage: "c.circle") }
                    }
                }
                .honbakoPaperRows()
            }
            .honbakoPaperListBackground()
            .navigationTitle("Extension Terms")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Agree") { agree() }
                        .accessibilityIdentifier("Honbako.ExtensionTerms.Agree")
                }
            }
        }
        .honbakoTint()
    }

    private func point(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        Label { Text(text) } icon: { Image(systemName: symbol) }
    }
}
#endif
