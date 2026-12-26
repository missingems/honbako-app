#if DEBUG
import QuartzCore
import UIKit

@MainActor
enum ReaderSpreadDebugLog {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "HonbakoDebugSpreads") }
    private static let start = CACurrentMediaTime()
    private static var url: URL { FileManager.default.temporaryDirectory.appendingPathComponent("honbako-spreads.txt") }

    private static var watchingMain = false
    static func watchMainThread() {
        guard isOn, !watchingMain else { return }
        watchingMain = true
        var woke = CACurrentMediaTime()
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue
            | CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, activity in
            let now = CACurrentMediaTime()
            if activity == .afterWaiting { woke = now; return }
            if now - woke > 0.02 {
                let busy = now - woke
                MainActor.assumeIsolated { note(String(format: "MAIN busy %.0f ms", busy * 1000)) }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    static func note(_ line: @autoclosure () -> String) {
        guard isOn else { return }
        let text = String(format: "%.3f ", CACurrentMediaTime() - start) + line() + "\n"
        guard let data = text.data(using: .utf8) else { return }
        let url = url
        writer.async {
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    private static let writer = DispatchQueue(label: "honbako.spreads-log", qos: .utility)

    static func shading(of view: UIView) -> (count: Int, alpha: CGFloat) {
        let lights = view.layer.sublayers?.filter { $0.name == ReaderBookSpineView.bindingLightingName } ?? []
        let alpha = lights.reduce(CGFloat(0)) { sum, light in
            guard !light.isHidden, let gradient = light.sublayers?.first as? CAGradientLayer,
                  let first = gradient.colors?.first, CFGetTypeID(first as CFTypeRef) == CGColor.typeID else { return sum }
            return sum + CGFloat(light.opacity) * (first as! CGColor).alpha
        }
        return (lights.count, alpha)
    }
}
#endif
