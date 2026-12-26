#if HONBAKO_JAVA_EXTENSIONS
import SwiftUI

enum HonbakoAdultExtensions {
    @MainActor static func set(_ shows: Bool) {
        UserDefaults.standard.set(shows, forKey: JavaExtensionPolicy.showsAdultKey)
        JavaExtensionUpdates.shared.settle()
        Task { await SourceList.shared.extensionsChanged() }
    }

    @MainActor static func binding(_ shows: Bool, confirming: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { shows }, set: { on in
            if on { confirming.wrappedValue = true } else { set(false) }
        })
    }
}

private struct HonbakoAdultExtensionsConfirmation: ViewModifier {
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.alert("Show 18+ Extensions?", isPresented: $isPresented) {
            Button("I’m 18 or Older") { HonbakoAdultExtensions.set(true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("18+ extensions can list content meant for adults. Turn this on only if you’re 18 or older.")
        }
    }
}

extension View {
    func honbakoAdultExtensionsConfirmation(_ isPresented: Binding<Bool>) -> some View {
        modifier(HonbakoAdultExtensionsConfirmation(isPresented: isPresented))
    }
}

struct HonbakoAdultExtensionsSection: View {
    let showsAdult: Bool
    var hidesMatches = false
    @Binding var confirming: Bool
    var updating: HonbakoExtensionUpdating?

    var body: some View {
        Section {
            if let updating {
                Toggle(isOn: Binding { updating.reminds } set: { updating.setReminds($0) }) {
                    Label("Update Reminders", systemImage: "bell")
                }
                .accessibilityIdentifier("Honbako.Extensions.UpdateReminders")
            }
            Toggle(isOn: HonbakoAdultExtensions.binding(showsAdult, confirming: $confirming)) {
                Label("Show 18+ Extensions", systemImage: "18.circle")
            }
            .accessibilityIdentifier("Honbako.ShowAdultExtensions.Row")
        } footer: {
            if hidesMatches { Text("Some extensions that match your search are marked 18+, so they’re hidden.") }
            else { Text("The 18+ mark comes from each extension’s author. It can be wrong or missing, so adult content can still appear.") }
        }
    }
}

struct HonbakoAdultExtensionsToolbarToggle: View {
    @AppStorage(JavaExtensionPolicy.showsAdultKey) private var showsAdult = false
    @State private var confirming = false

    var body: some View {
        Toggle(isOn: HonbakoAdultExtensions.binding(showsAdult, confirming: $confirming)) {
            Label("Show 18+ Extensions", systemImage: "18.circle")
        }
        .toggleStyle(.button)
        .accessibilityIdentifier("Honbako.ShowAdultExtensions")
        .honbakoAdultExtensionsConfirmation($confirming)
    }
}
#endif
