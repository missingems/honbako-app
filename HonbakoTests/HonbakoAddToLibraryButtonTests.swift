@testable import Honbako
import HonbakoKit
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Add to Library on a cover") struct HonbakoAddToLibraryButtonTests {
    private func book(_ key: String) -> HonbakoBook { HonbakoBook(manga: .init(sourceKey: "a", key: key, title: "Book \(key)")) }

    private func show(_ view: HonbakoAddMarkView, _ book: HonbakoBook, saved: Bool = false, adding: Bool = false, mirrored: Bool = false) {
        view.show(book, isInLibrary: saved, isAdding: adding, typeSize: .large, isBold: false, mirrored: mirrored)
        view.layoutIfNeeded()
    }

    @Test("It takes the tap until the book is on the shelf; then the tap is the cover's")
    func tapping() {
        let view = HonbakoAddMarkView()
        var added = 0
        view.add = { added += 1 }
        let inside = CGPoint(x: 4, y: 4)
        show(view, book("1"))
        #expect(view.hitTest(inside, with: nil) != nil, "The whole square, not only the glass")
        #expect(view.accessibilityActivate() && added == 1)
        #expect(view.accessibilityTraits == .button && view.accessibilityValue == "Book 1")
        #expect(view.accessibilityIdentifier == "Honbako.Add.a:1")
        let plus = view.symbol.image, label = view.accessibilityLabel
        show(view, book("1"), adding: true)
        #expect(view.hitTest(inside, with: nil) == nil)
        show(view, book("1"), saved: true)
        #expect(view.hitTest(inside, with: nil) == nil && !view.accessibilityActivate() && added == 1)
        #expect(view.symbol.image !== plus && view.symbol.alpha == 1)
        #expect(view.accessibilityTraits == .none && view.accessibilityLabel != label)
    }

    @Test("It stands in the trailing corner, in either direction")
    func corner() {
        let view = HonbakoAddMarkView()
        func place() -> CGRect { view.symbol.convert(view.symbol.bounds, to: view) }
        show(view, book("1"))
        #expect(view.bounds.size == CGSize(width: 48, height: 48))
        #expect(place() == CGRect(x: 10, y: 10, width: 32, height: 32))
        show(view, book("1"), mirrored: true)
        #expect(place() == CGRect(x: 6, y: 10, width: 32, height: 32))
    }

    @Test("The plus, the check and the spinner lie in the glass: they turn light or dark with it, and move with it")
    func inkBelongsToTheGlass() throws {
        let view = HonbakoAddMarkView()
        show(view, book("1"))
        let glass = try #require(view.subviews.first as? UIVisualEffectView)
        #expect(view.subviews.count == 1, "Nothing lies beside it")
        #expect(glass.answersFinger)
        #expect(view.symbol.superview === glass.contentView && view.symbol.tintColor == .label)
        #expect(view.spinner == nil, "Hardly any cover needs one")

        show(view, book("1"), adding: true)
        let spinner = try #require(view.spinner)
        #expect(spinner.superview === glass.contentView && spinner.frame == view.symbol.frame)
        #expect(spinner.alpha == 1 && view.symbol.alpha == 0 && !spinner.isUserInteractionEnabled)
        show(view, book("1"), saved: true)
        #expect(view.spinner == nil && spinner.superview == nil && view.symbol.alpha == 1)
        #expect(view.symbol.superview === glass.contentView)
    }

    @Test("Used again for another cover, it shows nothing of the last one")
    func reuse() {
        let view = HonbakoAddMarkView()
        show(view, book("1"), adding: true)
        #expect(view.symbol.alpha == 0)
        view.leave()
        show(view, book("2"))
        #expect(view.spinner == nil)
        #expect(view.symbol.alpha == 1 && view.accessibilityValue == "Book 2" && view.isUserInteractionEnabled)
    }

    @Test("Put away, it holds on to nothing of its last tile, whose source may be removed")
    func putAway() {
        final class Tile { var added = 0 }
        let view = HonbakoAddMarkView()
        weak var gone: Tile?
        do {
            let tile = Tile()
            gone = tile
            view.add = { tile.added += 1 }
            show(view, book("1"))
            #expect(view.accessibilityActivate() && tile.added == 1)
        }
        #expect(gone != nil)
        view.leave()
        #expect(gone == nil && view.accessibilityValue == nil && view.accessibilityIdentifier == nil)
    }

    @Test("A view is only used again once its last tile has let go of it")
    func idleViews() {
        let idle = HonbakoIdleViews<UIView>(), host = UIView(), view = UIView()
        #expect(idle.take() == nil)
        host.addSubview(view)
        idle.put(view)
        #expect(idle.take() == nil)
        view.removeFromSuperview()
        #expect(idle.take() === view && idle.take() == nil)
        for _ in 0..<100 { idle.put(UIView()) }
        var kept = 0
        while idle.take() != nil { kept += 1 }
        #expect(kept == 48, "And no more are kept than two screens of a large iPad")
    }

    @Test("In a grid it keeps to its square and its place on the cover")
    func layout() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let button = HonbakoAddToLibraryButton(book: book("1"), isInLibrary: false, isAdding: false, add: {})
        let host = UIHostingController(rootView: Color.gray.frame(width: 150, height: 220).overlay(alignment: .bottomTrailing) { button })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 300, height: 400)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        func find(_ view: UIView) -> HonbakoAddMarkView? {
            (view as? HonbakoAddMarkView) ?? view.subviews.lazy.compactMap(find).first
        }
        for _ in 0..<20 where find(host.view)?.window == nil {
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        let mark = try #require(find(host.view))
        #expect(mark.bounds.size == HonbakoAddMarkView.size)
        for point in [CGPoint(x: 26, y: 26), CGPoint(x: 3, y: 3)] {
            let hit = window.hitTest(mark.convert(point, to: window), with: nil)
            #expect(hit?.isDescendant(of: mark) == true, "\(point)")
        }
        let cover = window.hitTest(mark.convert(CGPoint(x: -20, y: -20), to: window), with: nil)
        #expect(cover?.isDescendant(of: mark) != true)
    }
}
