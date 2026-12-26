import SwiftUI

struct HonbakoYourDataView: View {
    @ObservedObject private var automation = HonbakoAutomationService.shared
    @ObservedObject private var pro = HonbakoProStore.shared

    var body: some View {
        List {
            Group {
                Section("Linked to You") {
                    #if HONBAKO_ADS
                    row("Ads", "megaphone", isOn: !pro.hasPro,
                        "To show ads, Google receives an identifier for your device, your rough location, and which ads you see or tap. Ads aren’t personalized. Honbako Pro has no ads.")
                    #endif
                    row("Remote MCP", "point.3.connected.trianglepath.dotted", isOn: automation.isEnabled && automation.usesManagedRemote,
                        "If you connect an AI remotely, Honbako’s server keeps an ID and notification token for this device, Apple’s record of your app download, and a copy of what you allow in MCP Permissions: your book list, sources, reading place, and what the AI asks for. Local MCP doesn’t use the server.")
                }
                Section("Not Linked to You") {
                    row("Purchases", "bag", "RevenueCat checks Honbako Pro purchases using a random ID.")
                    #if HONBAKO_ADS
                    row("Diagnostics", "gauge.with.needle", "Google receives how well ads load and any errors they have.")
                    #endif
                }
                Section("Not Collected") {
                    row("Library and Reading", "books.vertical", "Without Remote MCP, your books, reading history, tags, and downloads stay on this device.")
                    row("iCloud Sync", "icloud", "If it’s on, a copy is kept in your own iCloud. Honbako can’t see it.")
                    row("Sources and Servers", "externaldrive", "Honbako asks the ones you add directly. Like any website, they see your requests.")
                }
                Section {
                    if HonbakoChapterAds.shared.offersPrivacyChoices {
                        Button { HonbakoChapterAds.shared.showPrivacyChoices() } label: {
                            Label("Ad Privacy Choices", systemImage: "hand.raised")
                        }
                        .accessibilityIdentifier("Honbako.Settings.AdPrivacy")
                    }
                    Link(destination: HonbakoPaywallView.privacyURL) { Label("Privacy Policy", systemImage: "doc.text") }
                        .accessibilityIdentifier("Honbako.YourData.PrivacyPolicy")
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .navigationTitle("Your Data")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: LocalizedStringKey, _ symbol: String, isOn: Bool? = nil, _ words: LocalizedStringKey) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title)
                    Spacer()
                    if let isOn { Text(isOn ? "On" : "Off").foregroundStyle(.secondary) }
                }
                Text(words).font(.subheadline).foregroundStyle(.secondary)
            }
        } icon: { Image(systemName: symbol) }
        .accessibilityElement(children: .combine)
    }
}
