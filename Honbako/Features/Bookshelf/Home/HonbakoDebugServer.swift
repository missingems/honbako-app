#if DEBUG
import HonbakoKit
import SwiftUI

@MainActor
enum HonbakoDebugServer {
    nonisolated static let key = "komga.debug"

    nonisolated private static var address: String? { UserDefaults.standard.string(forKey: "HonbakoDebugServer") }

    nonisolated static let source: HonbakoKit.Source? = address.map { address in
        guard UserDefaults.standard.string(forKey: key + ".server") != address else {
            return .komga(key: key, name: "Pretend Server", server: address)
        }
        UserDefaults.standard.set(address, forKey: key + ".server")
        HonbakoSecrets.set("pretend", forKey: key + ".login.username")
        HonbakoSecrets.set("pretend", forKey: key + ".login.password")
        return .komga(key: key, name: "Pretend Server", server: address)
    }

    static var selectedKey: String? {
        address != nil && UserDefaults.standard.bool(forKey: "HonbakoDebugServerShows") ? key : nil
    }

    private static var driven = false

    static func drive(_ model: HonbakoSourceBrowseModel, add: ((HonbakoBook) async -> Void)?,
                      openBook: @escaping (HonbakoBook, HonbakoBookTransitionSource?) -> Void) async {
        guard model.source.key == key, model.phase == .loaded, !driven else { return }
        driven = true
        let saves = UserDefaults.standard.integer(forKey: "HonbakoDebugServerSaves")
        let opens = UserDefaults.standard.integer(forKey: "HonbakoDebugServerOpens")
        Task {
            for book in model.books.prefix(saves) { await add?(book) }
            if saves > 0 { HonbakoLoadProbe.mark("saved") }
            guard opens > 0, model.books.count >= opens else { return }
            try? await Task.sleep(for: .seconds(3))
            openBook(model.books[opens - 1], nil)
        }
    }
}
#endif
