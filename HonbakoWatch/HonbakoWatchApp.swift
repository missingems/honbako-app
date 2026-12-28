import SwiftUI

@main
struct HonbakoWatchApp: App {
    @State private var remote = Remote()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RemoteView(remote: remote)
        }
        .onChange(of: phase, initial: true) { _, phase in
            if phase == .background { remote.rest() } else { remote.wake() }
        }
    }
}
