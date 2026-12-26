@testable import Honbako
import Testing
import UIKit
import HonbakoKit

@MainActor
struct HonbakoGridBookEditionTests {
    @Test("A new tile is never printed while it is laid out: it is paper, and its title page is made when it is wanted")
    func titlePageIsNotPrintedDuringLayout() {
        let book = HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "cold-placeholder",
            key: "unsized", title: "Visible cover"))
        let view = HonbakoGridBookView(frame: .zero)
        view.configure(book: book)
        #expect(view.image == nil && view.coverArtwork == nil,
            "Do not draw an oversized bitmap before SwiftUI supplies a size")
        view.frame = CGRect(x: 0, y: 0, width: 150, height: 220)
        view.setNeedsLayout(); view.layoutIfNeeded()
        #expect(view.image == nil, "Drawing it here is what held up the scroll")
        #expect(view.backgroundColor?.cgColor.alpha == 1, "Until then the tile is a sheet of its paper")
        view.ensurePrint()
        let print = view.image
        #expect(print != nil && print?.size == view.bounds.size)
        view.configure(book: book)
        view.setNeedsLayout(); view.layoutIfNeeded()
        view.ensurePrint()
        #expect(view.image === print, "An unchanged layout must not repaint its placeholder")
    }

    @Test("A book picked up before its cover has come has its unlit title page at once")
    func immediateColdPlaceholder() {
        let view = HonbakoGridBookView(frame: CGRect(x: 0, y: 0, width: 150, height: 200))
        view.configure(book: HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "cold-placeholder",
            key: "book", title: "Visible cover")))
        view.ensurePrint()
        #expect(view.image != nil && view.coverArtwork === view.image)
        #expect(view.renderedBookPose == nil, "An early pickup must keep the visible flat edition")
    }

    @Test("A flat pickup stays unchanged when a legacy rendered edition arrives")
    func pinnedFlatEdition() {
        let view = HonbakoGridBookView(frame: CGRect(x: 0, y: 0, width: 150, height: 200))
        let print = artwork(.white)
        let physical = artwork(.black)
        view.applyFlatEdition(cover: print)
        #expect(view.renderedBookPose == nil)
        view.beginBookTransition()
        view.applyRenderedEdition(cover: print, rendered: physical)
        #expect(view.image === print && view.coverArtwork === print)
        #expect(view.renderedBookPose == nil)
        view.endBookTransition()
        #expect(view.image === print && view.renderedBookPose == nil)
    }

    @Test("Legacy rendered covers never reintroduce lighting or a physical tilt")
    func legacyRenderUsesUnmodifiedPrint() {
        let view = HonbakoGridBookView(frame: CGRect(x: 0, y: 0, width: 136, height: 200))
        let print = artwork(.white)
        view.applyRenderedEdition(cover: print, rendered: artwork(.black))
        #expect(view.image === print)
        #expect(view.coverArtwork === print)
        #expect(view.renderedBookPose == nil)
        #expect(view.accessibilityIdentifier == "Honbako.Grid.Cover")
    }

    @Test("A late cover cannot change the picked-up or newly returned book")
    func pinnedEdition() {
        let view = HonbakoGridBookView(frame: CGRect(x: 0, y: 0, width: 150, height: 200))
        let first = artwork(.white)
        let loaded = artwork(.black)
        view.applyRenderedEdition(cover: first, rendered: first)
        view.beginBookTransition()
        view.applyRenderedEdition(cover: loaded, rendered: loaded)
        #expect(view.image === first && view.coverArtwork === first)
        view.endBookTransition()
        #expect(view.image === first && view.coverArtwork === first,
                "Finishing the return must not reveal a brighter late-loaded edition")
        view.applyRenderedEdition(cover: loaded, rendered: loaded)
        #expect(view.image === first && view.coverArtwork === first)
    }

    @Test("Pending art updates atomically only after the returned tile leaves and reappears")
    func deferredRefreshAfterReturn() {
        let view = HonbakoGridBookView(frame: CGRect(x: 0, y: 0, width: 150, height: 200))
        let first = artwork(.white)
        let loaded = artwork(.black)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 700))
        window.addSubview(view)
        view.applyRenderedEdition(cover: first, rendered: first)
        view.beginBookTransition()
        view.applyRenderedEdition(cover: loaded, rendered: loaded)
        view.removeFromSuperview()
        window.addSubview(view)
        view.endBookTransition()
        #expect(view.image === first && view.coverArtwork === first)
        view.removeFromSuperview()
        window.addSubview(view)
        #expect(view.image === loaded && view.coverArtwork === loaded)
    }

    private func artwork(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        }
    }
}
