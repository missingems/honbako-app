import Combine
import Foundation

class BaseObservingViewController: BaseViewController {
    private var subscriptions = Set<AnyCancellable>()

    func observe() {}

    override func viewDidLoad() {
        defer { observe() }
        super.viewDidLoad()
    }

    func addObserver(forName name: Notification.Name, object _: Any? = nil, using receive: @escaping (Notification) -> Void) {
        NotificationCenter.default.publisher(for: name).sink(receiveValue: receive).store(in: &subscriptions)
    }

    func addObserver(forName name: String, object: Any? = nil, using receive: @escaping (Notification) -> Void) {
        addObserver(forName: Notification.Name(name), object: object, using: receive)
    }
}
