import CoreGraphics
import Foundation

final class SideMargins: @unchecked Sendable {
    struct Margins: Equatable {
        var isOn = false
        var percent: CGFloat = 0
        var orientation: String?
        var isPortrait = true

        var narrows: Bool {
            isOn && (orientation == "both" || orientation == (isPortrait ? "portrait" : "landscape"))
        }

        func contentWidth(in width: CGFloat) -> CGFloat {
            guard width > 0 else { return 0 }
            return narrows ? width * (100 - percent) / 100 : width
        }
    }

    @MainActor var onSettingsChanged: (() -> Void)?

    private let lock = NSLock()
    private var current: Margins
    private var observers: [any NSObjectProtocol] = []

    init(defaults: UserDefaults = .standard) {
        current = Margins(isOn: defaults.bool(forKey: "Reader.pillarbox"),
                          percent: defaults.double(forKey: "Reader.pillarboxAmount"),
                          orientation: defaults.string(forKey: "Reader.pillarboxOrientation"))
        follow("Reader.pillarbox") { $0.isOn = $1 as? Bool ?? false }
        follow("Reader.pillarboxAmount") { margins, value in
            if let percent = value as? Double { margins.percent = percent }
        }
        follow("Reader.pillarboxOrientation") { $0.orientation = $1 as? String ?? "both" }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    var now: Margins { lock.withLock { current } }

    @discardableResult
    func change(_ edit: (inout Margins) -> Void) -> Bool {
        lock.withLock {
            let old = current
            edit(&current)
            return current != old
        }
    }

    private func follow(_ setting: String, _ apply: @escaping (inout Margins, Any?) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: .init(setting), object: nil, queue: nil) { [weak self] change in
            guard let self, self.change({ apply(&$0, change.object) }) else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated { self.onSettingsChanged?() }
            } else {
                Task { @MainActor [weak self] in self?.onSettingsChanged?() }
            }
        })
    }
}
