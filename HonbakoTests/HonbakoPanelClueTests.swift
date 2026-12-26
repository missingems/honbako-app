@testable import Honbako
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoPanelClueTests {
    @Test("The little page is numbered in reading order, and the taps end where they began")
    func readingOrder() {
        let manga = HonbakoPanelCluePage.panels(readsRightToLeft: true), comic = HonbakoPanelCluePage.panels(readsRightToLeft: false)
        #expect(manga[0].minX > manga[1].maxX && comic[0].maxX < comic[1].minX)
        #expect(manga[2] == comic[2] && manga[2].minY > manga[0].maxY)
        var panel = 0
        for step in HonbakoPanelClueView.steps {
            #expect(step.panel == panel + (step.side == .next ? 1 : -1))
            panel = step.panel
        }
        #expect(panel == 0)
    }

    @Test("The illustration fits every screen it can start on", arguments: [
        ("clue-outer-portrait", CGSize(width: 440, height: 690), true, DynamicTypeSize.large, "en"),
        ("clue-outer-landscape", CGSize(width: 678, height: 466), true, .large, "ja"),
        ("clue-phone-ltr-large-text", CGSize(width: 375, height: 667), false, .accessibility1, "fr")
    ])
    func renders(name: String, size: CGSize, rightToLeft: Bool, type: DynamicTypeSize, language: String) async throws {
        let view = HonbakoPanelClueView(readsRightToLeft: rightToLeft)
            .environment(\.dynamicTypeSize, type).environment(\.locale, Locale(identifier: language))
        let host = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        for _ in 0..<8 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(40)) }
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        #expect(image.size == size)
        if let directory = ProcessInfo.processInfo.environment["HONBAKO_COVER_PREVIEW_DIR"], !directory.isEmpty {
            try image.pngData()?.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    @Test("The blur around the first panel comes in from clear")
    func blurFadesIn() async throws {
        let page = ReaderPageView(parent: nil, temporaryPageStore: ReaderTemporaryPageStore())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        page.frame = window.bounds
        window.addSubview(page)
        window.isHidden = false
        defer { window.isHidden = true }
        let art = HonbakoSampleBooks.image(book: 1, page: 1)
        page.setPageImage(art)
        window.layoutIfNeeded()
        page.honbakoFocus(on: [CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.3)], backdrop: art.cgImage, duration: 0.4)
        let blur = try #require(page.imageView.subviews.first { !$0.isHidden && $0.layer.mask != nil && ($0 as? UIImageView)?.image != nil })
        let fade = try #require(blur.layer.animation(forKey: "opacity") as? CABasicAnimation)
        let from = (fade.fromValue as? NSNumber)?.doubleValue ?? 1
        #expect(abs((fade.isAdditive ? Double(blur.layer.opacity) + from : from)) < 0.01, "It starts clear, not already on")
        #expect(fade.duration >= 0.4)
    }
}
