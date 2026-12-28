import HonbakoKit
import SwiftUI
import WebKit

struct SourceSettingsView: View {
    let source: HonbakoKit.Source
    var isPushed = false
    @Environment(\.dismiss) private var dismiss
    @State private var answer: Result<[SettingSection], Error>?
    @State private var question = 0
    @State private var resets = 0
    @State private var asksToReset = false
    @State private var asksToClear = false

    private var sections: [SettingSection] { (try? answer?.get()) ?? [] }

    var body: some View {
        Form {
            Group {
                Section { SourceTitleRow(source: source) }
                if OwnServer(source: source.key) != nil, !SourceKey.isExtension(source.key) { ServerSyncSection(server: source.key).id(resets) }
                switch answer {
                case nil: Section { ProgressView().frame(maxWidth: .infinity) }
                case .failure(let error): Section { ErrorView(error: error) { await ask() } }
                case .success:
                    ForEach(Array(sections.enumerated()), id: \.offset) { SettingSectionView(section: $0.element, source: source) }
                        .id(resets)
                }
                Section {
                    Button("source.clearCache", role: .destructive) { asksToClear = true }
                        .alert("source.clearCache", isPresented: $asksToClear) {
                            Button("general.cancel", role: .cancel) {}
                            Button("source.clearCache", role: .destructive) { Task { await source.forgetSiteData() } }
                        } message: { Text("source.clearCache.message") }
                    if !sections.isEmpty || source.languages.count > 1 {
                        Button("source.reset", role: .destructive) { asksToReset = true }
                            .alert("source.reset", isPresented: $asksToReset) {
                                Button("general.cancel", role: .cancel) {}
                                Button("source.reset", role: .destructive, action: reset)
                            } message: { Text(String(format: NSLocalizedString("source.reset.message"), source.name)) }
                    }
                }
            }
            .honbakoPaperRows()
        }
        .scrollDismissesKeyboard(.immediately)
        .modifier(SourceSettingsPlace(isPushed: isPushed) { dismiss() })
        .task(id: question) { await ask() }
        .onReceive(NotificationCenter.default.publisher(for: .init("refresh-settings"))) { _ in question += 1 }
    }

    private func ask() async {
        let result: Result<[SettingSection], Error>
        do { result = .success(try await source.settingSections()) } catch { result = .failure(error) }
        if !Task.isCancelled { answer = result }
    }

    private func reset() {
        SourceKey.forgetSettings(of: source.key)
        resets += 1
        for part in ["content", "settings", "listings", "filters"] {
            NotificationCenter.default.post(name: .init("refresh-\(part)"), object: nil)
        }
    }
}

private struct SourceSettingsPlace: ViewModifier {
    let isPushed: Bool
    let close: () -> Void

    func body(content: Content) -> some View {
        if isPushed {
            content.honbakoPaperListBackground().honbakoPageTitle(Text("source.settings"))
        } else {
            content.honbakoSheetPaper()
                .navigationTitle("source.settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { SheetCloseButton(action: close) } }
        }
    }
}

extension HonbakoKit.Source {
    @MainActor
    func forgetSiteData() async {
        let hosts = urls.compactMap { $0.host()?.lowercased() }
        func isOurs(_ domain: String) -> Bool {
            let name = domain.lowercased().trimmingCharacters(in: ["."])
            return !name.isEmpty && hosts.contains { $0 == name || $0.hasSuffix("." + name) || name.hasSuffix("." + $0) }
        }
        let jar = HTTPCookieStorage.shared
        jar.cookies?.filter { isOurs($0.domain) }.forEach(jar.deleteCookie)

        let (web, kinds) = (WKWebsiteDataStore.default(), WKWebsiteDataStore.allWebsiteDataTypes())
        let sites = Set(urls.compactMap(\.domain))
        await web.removeData(ofTypes: kinds, for: await web.dataRecords(ofTypes: kinds).filter { sites.contains($0.displayName) })
    }
}
