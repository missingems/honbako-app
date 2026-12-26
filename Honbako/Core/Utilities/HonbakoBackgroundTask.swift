import UIKit

@MainActor
protocol HonbakoBackgroundTimeGiving {
    func beginBackgroundTask(withName taskName: String?,
                             expirationHandler handler: (@MainActor @Sendable () -> Void)?) -> UIBackgroundTaskIdentifier
    func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier)
}

extension UIApplication: HonbakoBackgroundTimeGiving {}

@MainActor
final class HonbakoBackgroundTask {
    private let giver: any HonbakoBackgroundTimeGiving
    private var id: UIBackgroundTaskIdentifier = .invalid

    init(_ name: String, from giver: (any HonbakoBackgroundTimeGiving)? = nil) {
        self.giver = giver ?? UIApplication.shared
        id = self.giver.beginBackgroundTask(withName: name) { self.end() }
    }

    func end() {
        guard id != .invalid else { return }
        giver.endBackgroundTask(id)
        id = .invalid
    }
}
