import AsyncDisplayKit
import Combine
import Foundation

class BaseObservingCellNode: ASCellNode {
    private let observerLock = NSLock()
    private var observers: [AnyCancellable] = []

    func addObserver(
        forName name: Notification.Name,
        object _: Any? = nil,
        using receive: @escaping (Notification) -> Void
    ) {
        let subscription = NotificationCenter.default.publisher(for: name).sink(receiveValue: receive)
        observerLock.withLock { observers.append(subscription) }
    }

    func addObserver(
        forName name: String,
        object: Any? = nil,
        using receive: @escaping (Notification) -> Void
    ) {
        addObserver(forName: Notification.Name(name), object: object, using: receive)
    }
}
