import Foundation

@MainActor
final class ServerSyncStatus: ObservableObject {
    static let shared = ServerSyncStatus()

    @Published private(set) var lastAnswer: [String: Date] = [:]
    @Published private(set) var problems: [String: String] = [:]
    @Published private(set) var isBusy: Set<String> = []

    func answered(_ server: String) {
        lastAnswer[server] = Date()
        problems[server] = nil
    }

    func failed(_ server: String, _ error: any Error) {
        problems[server] = ServerPlaces.isSilence(error)
            ? String(localized: "The server didn’t answer. What you read is kept and sent later.")
            : error.honbakoDescription()
    }

    func sync(_ server: String) async {
        guard isBusy.insert(server).inserted else { return }
        problems[server] = nil
        _ = await ServerPlaces.shared.catchUp(server: server)
        isBusy.remove(server)
    }
}
