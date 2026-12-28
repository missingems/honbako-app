import HonbakoKit
import SwiftUI

enum HonbakoServerState: Equatable {
    case checking, connected, silent, signedOut

    var title: LocalizedStringKey {
        switch self {
        case .checking: "Checking…"
        case .connected: "Connected"
        case .silent: "Not Answering"
        case .signedOut: "Sign In Again"
        }
    }

    var problem: LocalizedStringKey? {
        switch self {
        case .checking, .connected: nil
        case .silent, .signedOut: title
        }
    }

    init(_ error: any Error) {
        self = HonbakoOpenFailure.signal(for: error) == .notSignedIn || error as? SourceError == .message("Forbidden") ? .signedOut : .silent
    }

    static func ask(_ source: HonbakoKit.Source) async -> Self {
        do {
            _ = try await source.searchBooks(query: nil, page: 1, filters: [])
            return .connected
        } catch { return Self(error) }
    }
}

@MainActor
final class HonbakoServerStates: ObservableObject {
    @Published private var known: [String: HonbakoServerState] = [:]

    subscript(server: String) -> HonbakoServerState { known[server] ?? .checking }

    func ask(_ servers: [String]) async {
        await withTaskGroup(of: (String, HonbakoServerState).self) { group in
            for server in servers {
                group.addTask {
                    guard let source = await SourceList.shared.source(server) else { return (server, .checking) }
                    return (server, await HonbakoServerState.ask(source))
                }
            }
            for await (server, state) in group where !Task.isCancelled { known[server] = state }
        }
    }
}

extension ServerAccount {
    var host: String {
        guard let url = URL(string: typedAddress), let host = url.host() else { return typedAddress }
        let path = url.path == "/" ? "" : url.path
        return host + (url.port.map { ":\($0)" } ?? "") + path
    }
}

struct HonbakoShelfAccess {
    let store: HonbakoLibraryStore
    let browse: (_ source: String) -> Void
    let open: (HonbakoBook) -> Void
}

extension EnvironmentValues {
    @Entry var honbakoShelfAccess: HonbakoShelfAccess?
}
