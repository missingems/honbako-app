import SwiftUI

struct HonbakoAddSourceListView: View {
    var didAddToServer: ((_ server: String, _ store: SuwayomiExtensionStore.Store) async -> Void)?
    #if HONBAKO_JAVA_EXTENSIONS
    var didAddToDevice: ((JavaExtensionRepositories.Repository) async -> Void)?
    #endif
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var adding = false
    @State private var errorMessage: String?
    @FocusState private var focused: Bool
    #if HONBAKO_JAVA_EXTENSIONS
    @State private var termsPresented = false
    #endif

    private var url: URL? { HonbakoRepositoryAddress.url(from: address) }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("https://…/index.min.json", text: $address)
                            .textContentType(.URL).keyboardType(.URL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($focused).disabled(adding)
                            .onChange(of: address) { errorMessage = nil }
                            .accessibilityIdentifier("Honbako.Sources.ListURL")
                        PasteButton(payloadType: String.self) { strings in
                            guard let pasted = strings.first else { return }
                            address = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                        .disabled(adding)
                    } header: { Text("Repository Link") }
                    footer: {
                        Text("Paste a repository link. It usually ends in index.min.json.")
                    }
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("Honbako.Sources.ListError")
                    }
                }
                .honbakoPaperRows()
            }
            .honbakoPaperListBackground()
            .navigationTitle("Add Repository")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(adding) }
                ToolbarItem(placement: .confirmationAction) {
                    Button { submit() } label: {
                        if adding { ProgressView() } else { Text("Add") }
                    }
                    .disabled(url == nil || adding)
                    .accessibilityIdentifier("Honbako.Sources.AddList")
                }
            }
            .task { focused = true }
            .interactiveDismissDisabled(adding)
            #if HONBAKO_JAVA_EXTENSIONS
            .sheet(isPresented: $termsPresented) {
                HonbakoExtensionTermsView {
                    JavaExtensionPolicy.acceptTerms()
                    termsPresented = false
                    submit()
                }
            }
            #endif
        }
        .honbakoTint()
    }

    private func submit() {
        guard let url, !adding else { return }
        adding = true
        Task {
            switch await add(url) {
                case let .server(server, store): await didAddToServer?(server, store); dismiss()
                #if HONBAKO_JAVA_EXTENSIONS
                case let .device(repository): await didAddToDevice?(repository); dismiss()
                case .needsTerms: termsPresented = true
                #endif
                case let .problem(problem): errorMessage = problem
            }
            adding = false
        }
    }

    private enum Outcome {
        case server(String, SuwayomiExtensionStore.Store)
        #if HONBAKO_JAVA_EXTENSIONS
        case device(JavaExtensionRepositories.Repository)
        case needsTerms
        #endif
        case problem(String)
    }

    private func add(_ url: URL) async -> Outcome {
        if let problem = HonbakoRepositoryAddress.knownProblem(url) { return .problem(problem) }
        let fetched = try? await URLSession.shared.data(from: url)
        let response = fetched?.1 as? HTTPURLResponse
        if SuwayomiExtensionStore.isExtensionRepository(url: url, data: fetched?.0) {
            #if HONBAKO_JAVA_EXTENSIONS
            if JavaExtensionRuntime.isAvailable {
                guard JavaExtensionPolicy.isSecure(url) else { return .problem(JavaExtensionPolicy.insecureRepositoryMessage) }
                guard JavaExtensionPolicy.hasAcceptedTerms() else { return .needsTerms }
                do { return .device(try await JavaExtensionRepositories.add(url: url)) }
                catch { return .problem(error.honbakoDescription()) }
            }
            #endif
            return await addToServer(url)
        }
        guard let response else { return .problem(String(localized: "Couldn’t reach this link. Check your connection and the link, then try again.")) }
        guard (200..<300).contains(response.statusCode) else {
            return .problem(String(localized: "Nothing was found at this link. Check that it’s complete and current."))
        }
        return .problem(String(localized: "This link isn’t a repository list. Use the link that ends in index.min.json, not the project’s web page."))
    }

    private func addToServer(_ url: URL) async -> Outcome {
        guard let server = await SuwayomiExtensionStore.servers().first else {
            return .problem(String(localized: "This is an extension repository. Its extensions need a Personal Server: connect one in Personal Server, then add this link again."))
        }
        do {
            let store = try await SuwayomiExtensionStore(server: server.key).addStore(url: url)
            return .server(server.key, store)
        } catch {
            return .problem(String(localized: "\(server.name) couldn’t add this repository: \(error.honbakoDescription())"))
        }
    }
}

enum HonbakoRepositoryAddress {
    static func url(from text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard var components = URLComponents(string: text),
              ["https", "http"].contains(components.scheme?.lowercased() ?? ""),
              let host = components.host?.lowercased(), !host.isEmpty else { return nil }
        components.scheme = components.scheme?.lowercased()
        components.host = host
        let parts = components.path.split(separator: "/")
        if host == "github.com", parts.count >= 5, parts[2] == "blob" {
            components.host = "raw.githubusercontent.com"
            components.path = "/" + ([parts[0], parts[1]] + parts[3...]).joined(separator: "/")
        }
        return components.url
    }

    static func knownProblem(_ url: URL) -> String? {
        if url.host == "github.com", !url.pathComponents.contains("raw") {
            return String(localized: "This is a GitHub page, not a repository list. Open the project’s instructions and copy the link that ends in index.min.json.")
        }
        return nil
    }
}
