import SwiftUI

enum HonbakoExtensionsHelp {
    enum Runtime: Equatable {
        case device
        case personalServer

        #if DEBUG
        static let fixtureArgument = "-HonbakoExtensionsOnDeviceFixture"
        #endif

        static var current: Runtime {
            #if HONBAKO_JAVA_EXTENSIONS
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains(fixtureArgument) { return .device }
            #endif
            if JavaExtensionRuntime.isAvailable { return .device }
            #endif
            return .personalServer
        }
    }

    struct Callout: Hashable {
        enum Kind { case note, warning }
        let kind: Kind
        let text: String

        var symbol: String { kind == .note ? "info.circle" : "exclamationmark.triangle" }
    }

    struct Place: Hashable {
        let symbol: String
        let title: String
        let text: String
    }

    struct Item: Identifiable, Hashable {
        let id: String
        let question: String
        var answer: [String] = []
        var places: [Place] = []
        var callouts: [Callout] = []

        var words: [String] { [question] + answer + places.flatMap { [$0.title, $0.text] } + callouts.map(\.text) }
    }

    static func items(runtime: Runtime = .current) -> [Item] {
        let javaExtensions = runtime != .personalServer
        var items: [Item] = [
            Item(id: "what", question: String(localized: "What are extensions and repositories?"), answer: [
                String(localized: "An extension adds a source to Search, so you can find and read its titles in Honbako."),
                String(localized: "A repository is a list of extensions that someone shares as a link. You add the link, then choose which extensions to install."),
            ]),
            Item(id: "add", question: String(localized: "How do I add a repository?"), answer: [
                String(localized: "Copy the repository’s link. It usually ends in index.min.json."),
                String(localized: "In Repositories, tap the + button, paste the link and tap Add. Honbako checks the link first. Then open the repository and install the extensions you want."),
            ], callouts: [
                Callout(kind: .warning, text: String(localized: "Honbako doesn’t include or recommend any repositories. Add only repositories you trust and have the right to use.")),
            ]),
            Item(id: "where", question: String(localized: "Where do extensions run?"), places: places(runtime), callouts: [
                Callout(kind: .note, text: String(localized: "Installed extensions appear as sources in Search, wherever they run.")),
            ]),
        ]
        if javaExtensions {
            items.append(Item(id: "adult", question: String(localized: "What does Show 18+ Extensions do?"), answer: [
                String(localized: "It’s the first row in Repositories and in each repository."),
                String(localized: "When it’s off, extensions marked 18+ are hidden, and their sources stay out of Search. Turning it on asks you to confirm that you’re 18 or older."),
            ], callouts: [
                Callout(kind: .warning, text: String(localized: "The 18+ mark comes from each extension’s author. It can be wrong or missing, so adult content can still appear.")),
            ]))
            items.append(Item(id: "terms", question: String(localized: "Why do I agree to terms on each device?"), answer: [
                String(localized: "Your agreement is saved on each device and doesn’t sync, so each device asks once. If the terms change, Honbako asks again."),
                String(localized: "You agree to use only content you have the right to use, and not to get around paywalls or access controls."),
            ], callouts: [
                Callout(kind: .note, text: String(localized: "The Terms of Use and Copyright Policy below are the full terms.")),
            ]))
        }
        items.append(Item(id: "maintainers", question: String(localized: "Who maintains extensions?"), answer: [
            String(localized: "Each extension is made and updated by its author, not by Honbako. If one stops working, look for an update in Extensions, or ask its author for help."),
        ], callouts: [
            Callout(kind: .note, text: String(localized: "Honbako can’t fix problems inside an extension, or what a source shows.")),
        ]))
        if javaExtensions {
            items.append(Item(id: "icloud", question: String(localized: "What syncs through iCloud?"), answer: [
                String(localized: "With iCloud sync on, your repository links and the list of extensions you installed sync to your other devices. On each device, nothing is added until you choose to add it in Extensions."),
            ], callouts: [
                Callout(kind: .note, text: String(localized: "Extension files, passwords, sign-ins and source settings don’t sync.")),
            ]))
        }
        return items
    }

    private static func places(_ runtime: Runtime) -> [Place] {
        var places: [Place] = []
        switch runtime {
        case .device:
            places.append(Place(symbol: "iphone", title: String(localized: "On This Device"),
                                text: String(localized: "Extensions run inside Honbako on this device and connect to the sites they support.")))
        case .personalServer:
            break
        }
        places.append(Place(symbol: "externaldrive", title: String(localized: "Personal Server"),
                            text: String(localized: "A server you run yourself and connect in Personal Server. It loads pages and keeps sign-ins itself.")))
        return places
    }
}

struct HonbakoExtensionsHelpView: View {
    var runtime = HonbakoExtensionsHelp.Runtime.current
    var initiallyExpanded: Set<String> = []
    @State private var expanded: Set<String>?

    var body: some View {
        List {
            Group {
                ForEach(HonbakoExtensionsHelp.items(runtime: runtime)) { item in
                    Section {
                        DisclosureGroup(isExpanded: binding(item.id)) {
                            answer(item)
                        } label: {
                            Text(item.question).font(.headline)
                        }
                        .accessibilityIdentifier("Honbako.ExtensionsHelp.\(item.id)")
                    }
                }
                #if HONBAKO_JAVA_EXTENSIONS
                if runtime != .personalServer {
                    Section("Legal") {
                        Link(destination: JavaExtensionPolicy.termsURL) { Label("Terms of Use", systemImage: "doc.text") }
                        Link(destination: JavaExtensionPolicy.copyrightURL) { Label("Copyright Policy", systemImage: "c.circle") }
                    }
                }
                #endif
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .navigationTitle("Extensions Help")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { (expanded ?? initiallyExpanded).contains(id) }, set: { open in
            var set = expanded ?? initiallyExpanded
            if open { set.insert(id) } else { set.remove(id) }
            expanded = set
        })
    }

    @ViewBuilder private func answer(_ item: HonbakoExtensionsHelp.Item) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(item.answer, id: \.self) { Text($0) }
            ForEach(item.places, id: \.self) { place in
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(place.title).fontWeight(.semibold)
                        Text(place.text).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: place.symbol).foregroundStyle(.tint) }
                .accessibilityElement(children: .combine)
            }
            ForEach(item.callouts, id: \.self) { HonbakoHelpCallout(callout: $0) }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 6)
    }
}

struct HonbakoHelpCallout: View {
    let callout: HonbakoExtensionsHelp.Callout

    private var tint: Color { callout.kind == .note ? HonbakoPalette.accent : .orange }

    var body: some View {
        Label {
            Text(callout.text).foregroundStyle(.primary)
        } icon: {
            Image(systemName: callout.symbol).foregroundStyle(tint)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(tint.opacity(0.12), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(callout.kind == .note ? "Note" : "Warning") + Text(verbatim: ", ") + Text(callout.text))
    }
}
