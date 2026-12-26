@testable import Honbako
import Testing
import UIKit

@MainActor
struct HonbakoReaderStatusBarTests {
    @Test("The full-screen reader lets its content reveal and hide the status bar")
    func contentOwnsStatusVisibility() {
        let content = HonbakoStatusBarTestContent()
        let host = HonbakoDirectReaderController(content: content)
        #expect(host.childForStatusBarHidden === content)
        #expect(host.childForStatusBarStyle === content)
        #expect(host.prefersStatusBarHidden)
        content.hidden = false
        #expect(!host.prefersStatusBarHidden)
        content.hidden = true
        #expect(host.prefersStatusBarHidden)
    }
}

@MainActor
private final class HonbakoStatusBarTestContent: UIViewController {
    var hidden = true
    override var prefersStatusBarHidden: Bool { hidden }
}
