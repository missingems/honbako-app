import SwiftUI

struct HonbakoContactSection: View {
    var body: some View {
        Section {
            if let supportURL = URL(string: "mailto:jun@honbako.xyz") {
                Link(destination: supportURL) {
                    LabeledContent {
                        Text(verbatim: "jun@honbako.xyz")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    } label: {
                        Label("Support Email", systemImage: "envelope")
                    }
                }
                .accessibilityIdentifier("Honbako.Settings.SupportEmail")
            }
            Link(destination: HonbakoLinks.website) {
                LabeledContent {
                    Text(verbatim: "honbako.xyz")
                        .foregroundStyle(.secondary)
                } label: {
                    Label("Website", systemImage: "globe")
                }
            }
            .accessibilityIdentifier("Honbako.Settings.Website")
            Link(destination: HonbakoLinks.x) {
                LabeledContent {
                    Text(verbatim: "@nsjunxiu")
                        .foregroundStyle(.secondary)
                } label: {
                    Label("X", systemImage: "at")
                }
            }
            .accessibilityIdentifier("Honbako.Settings.X")
            Link(destination: HonbakoLinks.discord) {
                Label {
                    Text(verbatim: "Discord")
                } icon: {
                    Image(systemName: "bubble.left.and.bubble.right")
                }
            }
            .accessibilityIdentifier("Honbako.Settings.Discord")
            if HonbakoOpenSourceLicensesView.isAvailable {
                NavigationLink { HonbakoOpenSourceLicensesView() } label: {
                    Label("Open-Source Licenses", systemImage: "doc.text")
                }
                .accessibilityIdentifier("Honbako.Settings.OpenSourceLicenses")
            }
        } header: {
            Text("About")
        } footer: {
            Text("Created by @nsjunxiu")
                .accessibilityIdentifier("Honbako.Settings.Creator")
        }
    }
}
