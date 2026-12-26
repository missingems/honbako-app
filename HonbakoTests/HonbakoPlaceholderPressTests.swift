@testable import Honbako
import HonbakoKit
import Nuke
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoPlaceholderPressTests {
    @Test("A row of tiles without covers is laid out as paper, and gets its title pages on later frames")
    func titlePagesComeAfterTheLayout() async throws {
        let window = try window()
        defer { window.isHidden = true }
        let tiles = (0..<3).map { index in
            let tile = tile(at: index)
            window.addSubview(tile)
            tile.configure(book: book("Untitled \(index)"))
            tile.layoutIfNeeded()
            return tile
        }
        #expect(tiles.allSatisfy { $0.image == nil && $0.wantsPrint })
        try await wait { tiles.allSatisfy { $0.image != nil } }
        #expect(tiles.allSatisfy { $0.image?.size == $0.bounds.size && !$0.wantsPrint && !$0.hasLoadedCover })
    }

    @Test("Scrolled back to, a title page is there at once")
    func printedOnce() async throws {
        let window = try window()
        defer { window.isHidden = true }
        let book = book("Kept title page")
        let first = tile(at: 0)
        window.addSubview(first)
        first.configure(book: book)
        try await wait { first.image != nil }
        let again = tile(at: 1)
        window.addSubview(again)
        again.configure(book: book)
        again.layoutIfNeeded()
        #expect(again.image === first.image)
    }

    @Test("Title pages on screen turn dark, and take a new size, in the frame that does, all of them and with no fade")
    func turnWithTheScreen() async throws {
        let window = try window()
        defer { window.isHidden = true }
        let books = (0..<3).map { book("Turning \($0)") }
        let tiles = books.indices.map { index in
            let tile = tile(at: index)
            window.addSubview(tile)
            tile.configure(book: books[index], colorScheme: .light)
            return tile
        }
        try await wait { tiles.allSatisfy { $0.image != nil && $0.layer.sublayers?.isEmpty ?? true } }
        let light = tiles.map(\.image)
        for (tile, book) in zip(tiles, books) { tile.configure(book: book, colorScheme: .dark) }
        window.layoutIfNeeded()
        #expect(zip(tiles, light).allSatisfy { $0.image !== $1 && !$0.wantsPrint })
        #expect(tiles.allSatisfy { $0.layer.sublayers?.isEmpty ?? true }, "What the rest of the screen does has no fade either")

        for tile in tiles { tile.frame.size = CGSize(width: 90, height: 132) }
        window.layoutIfNeeded()
        #expect(tiles.allSatisfy { $0.image?.size == $0.bounds.size && !$0.wantsPrint })
    }

    @Test("A tile that has gone by is not printed")
    func goneByIsNotPrinted() async throws {
        let window = try window()
        defer { window.isHidden = true }
        let gone = tile(at: 0), stays = tile(at: 1)
        for tile in [gone, stays] {
            window.addSubview(tile)
            tile.configure(book: book("Going by"))
            tile.layoutIfNeeded()
        }
        gone.removeFromSuperview()
        try await wait { stays.image != nil }
        #expect(gone.image == nil)
    }

    @Test("The title page waits a moment for a cover on its way, and the cover takes over from it when it comes")
    func coverTakesOver() async throws {
        let window = try window()
        defer { window.isHidden = true }
        let green = try #require(UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30)).image { context in
            UIColor.green.setFill(); context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        }.pngData())
        let downloads = CoverDownloads(payload: green, isHeld: true)
        var configuration = ImagePipeline.Configuration(dataLoader: downloads)
        configuration.imageCache = ImageCache()
        let loader = HonbakoCoverArtworkLoader(pipeline: ImagePipeline(configuration: configuration))
        let book = HonbakoBook(manga: .init(sourceKey: "press-\(UUID())", key: "slow", title: "Slow cover \(UUID())",
            cover: "https://covers.example.org/\(UUID()).png"))
        let tile = HonbakoGridBookView(frame: CGRect(x: 20, y: 60, width: 136, height: 200), artworkLoader: loader)
        let began = ContinuousClock.now
        window.addSubview(tile)
        tile.configure(book: book)
        try await wait { tile.image != nil }
        #expect(ContinuousClock.now - began >= .seconds(HonbakoPlaceholderPress.patience), "A quick cover needs no title page")
        #expect(!tile.hasLoadedCover)
        let page = tile.image
        try await wait { downloads.addresses.count == 1 }
        downloads.letGo()
        try await wait { tile.hasLoadedCover }
        #expect(tile.image !== page && tile.image === loader.cachedCover(for: book))
        try await wait { tile.layer.sublayers?.isEmpty ?? true }
    }

    @Test("A book lifted before it is printed takes exactly the page it would have been printed with")
    func liftedTitlePageIsExact() throws {
        let window = try window()
        defer { window.isHidden = true }
        let book = HonbakoBook(manga: .init(sourceKey: "press", key: "lifted", title: "Lifted \(UUID())", authors: ["A. Writer"]))
        let tile = tile(at: 0)
        window.addSubview(tile)
        tile.configure(book: book, dynamicTypeSize: .large, colorScheme: .dark)
        tile.layoutIfNeeded()
        #expect(tile.image == nil)
        let source = try #require(HonbakoBookTransitionSource.capture(tile))
        defer { source.finish() }
        let lifted = try #require(source.coverArtwork)
        #expect((source.view as? UIImageView)?.image === lifted && tile.image === lifted)

        let renderer = ImageRenderer(content: BookPrintedFrontCover(book: book.presentation)
            .frame(width: tile.bounds.width, height: tile.bounds.height)
            .environment(\.dynamicTypeSize, .large).environment(\.colorScheme, .dark))
        renderer.scale = tile.traitCollection.displayScale
        #expect(lifted.pngData() == renderer.uiImage?.pngData())
        let corner = try #require(lifted.cgImage.flatMap { PageFixture.pixel($0, x: 2, y: 2) })
        let paper = UIColor.secondarySystemBackground.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        paper.getRed(&red, green: &green, blue: &blue, alpha: nil)
        for (printed, wanted) in [(corner.0, red), (corner.1, green), (corner.2, blue)] {
            #expect(abs(CGFloat(printed) - wanted * 255) <= 2)
        }
    }

    private func window() throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        return window
    }

    private func tile(at index: Int) -> HonbakoGridBookView {
        HonbakoGridBookView(frame: CGRect(x: 10 + CGFloat(index) * 120, y: 60, width: 110, height: 162))
    }

    private func book(_ title: String) -> HonbakoBook {
        HonbakoBook(manga: .init(sourceKey: "press", key: UUID().uuidString, title: "\(title) \(UUID())"))
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }
}

@MainActor
struct HonbakoShelfPressTests {
    private let red = HonbakoCoverTint(red: 0.9, green: 0.1, blue: 0.1), blue = HonbakoCoverTint(red: 0.1, green: 0.2, blue: 0.9)

    private func shape(_ binding: HonbakoBoundBook.Binding, size: CGSize = CGSize(width: 120, height: 176), pages: Int = 160) -> HonbakoShelfBook.Shape {
        .init(size: size, binding: binding, pages: pages, onRight: true, dark: false, scale: 2)
    }

    @Test("Paperbacks of one size share a body whatever their covers' colours; a hardback has cloth of its own")
    func sharedBodies() {
        typealias Key = HonbakoShelfBook.Key
        #expect(Key(shape(.paperback), tint: red) == Key(shape(.paperback), tint: blue))
        #expect(Key(shape(.paperback), tint: red) == Key(shape(.paperback), tint: nil), "So it needn't wait for a colour")
        #expect(Key(shape(.paperback), tint: nil) != Key(shape(.paperback, pages: 200), tint: nil))
        #expect(Key(shape(.hardback), tint: red) != Key(shape(.hardback), tint: blue))
        let grey = HonbakoCoverTint(red: 0.5, green: 0.5, blue: 0.5)
        #expect(Key(shape(.hardback), tint: grey) == Key(shape(.hardback), tint: nil), "Covers without colour share the plain cloth")
        #expect(shape(.paperback, size: CGSize(width: 120.1, height: 175.9)) == shape(.paperback), "To the half point")
    }

    @Test("A body once drawn is known at once, and has room for its shadow")
    func knownBodies() async throws {
        let key = HonbakoShelfBook.Key(shape(.paperback, size: CGSize(width: 101, height: 149)), tint: nil)
        let press = HonbakoShelfPress()
        #expect(press.known(key) == nil)
        async let one = press.make(key), other = press.make(key)
        let made = try #require(await one)
        #expect(await other === made, "Two tiles asking together get the same one")
        #expect(press.known(key) === made)
        let margin = HonbakoShelfBook.margin(149)
        #expect(made.size == CGSize(width: 101 + margin.left + margin.right, height: 149 + margin.top + margin.bottom))
    }

    @Test("In a grid, a body drawn before is there in the frame that shows the tile")
    func thereInTheFirstFrame() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let size = CGSize(width: 122, height: 180)
        let book = HonbakoBook(manga: .init(sourceKey: "press", key: "first-frame", title: "First frame"))
        let tile = Color.white.frame(width: size.width, height: size.height).modifier(HonbakoShelfBook(book: book))
            .frame(width: 260, height: 300).background(Color.white).environment(\.colorScheme, .light)
        func firstFrame() -> UIImage {
            let host = UIHostingController(rootView: tile)
            host.safeAreaRegions = []
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 260, height: 300)
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true; window.rootViewController = nil }
            window.layoutIfNeeded()
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
        }
        let shape = HonbakoShelfBook.Shape(size: size, binding: HonbakoBoundBook.binding(of: book),
            pages: HonbakoBoundBook.pages(of: book) / 40 * 40, onRight: HonbakoBoundBook.spineOnRight(book), dark: false,
            scale: scene.traitCollection.displayScale)
        #expect(await HonbakoShelfPress.shared.make(.init(shape, tint: nil)) != nil)
        let image = firstFrame()
        let foot = try #require(image.cgImage.flatMap { PageFixture.pixel($0, x: 130, y: Int((300 + size.height) / 2) + 2) })
        #expect(foot.0 < 250, "The foot of the book shows \(foot)")
    }
}
