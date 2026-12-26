@testable import Honbako
import Testing
import UIKit

@MainActor
struct HonbakoScreenClockTests {
    private final class Ticks: NSObject {
        var count = 0
        @objc func tick() { count += 1 }
    }

    private func ticks(of view: UIView?) async throws -> Int {
        let ticks = Ticks()
        let link = CADisplayLink.following(view, target: ticks, selector: #selector(Ticks.tick))
        link.add(to: .main, forMode: .common)
        defer { link.invalidate() }
        for _ in 0..<100 where ticks.count < 3 { try await Task.sleep(for: .milliseconds(20)) }
        return ticks.count
    }

    @Test func `The clock of the screen a view is on ticks`() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let view = UIView()
        window.addSubview(view)
        window.isHidden = false
        defer { window.isHidden = true }
        #expect(try await ticks(of: view) >= 3)
    }

    @Test func `A view on no screen still has a clock`() async throws {
        #expect(try await ticks(of: UIView()) >= 3)
        #expect(try await ticks(of: nil) >= 3)
    }
}
