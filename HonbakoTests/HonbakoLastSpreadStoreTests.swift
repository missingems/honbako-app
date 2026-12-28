@testable import Honbako
import Testing
import UIKit

struct HonbakoLastSpreadStoreTests {
    private func store() -> (HonbakoLastSpreadStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spreads-\(UUID().uuidString)")
        return (HonbakoLastSpreadStore(directory: directory), directory)
    }

    private func print(_ size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width / 2, height: size.height / 3))
        }
    }

    @Test("A book's last pages are kept on disk as sharp as the screen and come back with what they showed")
    func keepsAndReturns() async throws {
        let (store, directory) = store()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(store.facts(for: "a") == nil, "Nothing kept, nothing found")
        #expect(await store.print(for: "a") == nil)
        let facts = HonbakoLastSpreadStore.Facts(paired: true, rightToLeft: true, readingFraction: 0.5, pageCount: 180,
            viewportWidth: 1314, viewportHeight: 924, paper: HonbakoLastSpreadStore.name(of: .white))
        store.keep(print(CGSize(width: 2628, height: 1848)), facts: facts, for: "a")
        await store.flush()
        var stored = facts
        stored.earlierPages = 0
        #expect(store.facts(for: "a") == stored)
        let kept = try #require(await store.print(for: "a")?.cgImage)
        #expect(kept.width == 2628 && kept.height == 1848, "Kept whole")
        #expect(abs(Double(kept.width) / Double(kept.height) - 2628.0 / 1848) < 0.01, "And in proportion")
        #expect(store.facts(for: "b") == nil, "Each book has its own")
        store.forget("a")
        await store.flush()
        #expect(store.facts(for: "a") == nil)
    }

    @Test("A book's thickness is known without a file once the folder has been read, and follows what is kept")
    func pageCounts() async throws {
        let (store, directory) = store()
        defer { try? FileManager.default.removeItem(at: directory) }
        let facts = HonbakoLastSpreadStore.Facts(paired: true, rightToLeft: true, readingFraction: 0.5, pageCount: 180,
            viewportWidth: 1314, viewportHeight: 924, paper: HonbakoLastSpreadStore.name(of: .white))
        #expect(store.pageCount(for: "a") == nil)
        store.keep(print(CGSize(width: 200, height: 100)), facts: facts, for: "a")
        #expect(store.pageCount(for: "a") == 180, "At once, before anything is written")
        await store.flush()
        #expect(store.pageCount(for: "a") == 180)

        let next = HonbakoLastSpreadStore(directory: directory)
        #expect(next.pageCount(for: "a") == 180)
        #expect(next.pageCount(for: "b") == nil)
        let later = HonbakoLastSpreadStore(directory: directory)
        await later.flush()
        try FileManager.default.removeItem(at: directory)
        #expect(later.pageCount(for: "a") == 180, "No file is read for it any more")
        later.forget("a")
        #expect(later.pageCount(for: "a") == nil)
    }

    @Test("The pages just before the kept place are kept with it, nearest first, and go when it is replaced")
    func keepsEarlierPages() async throws {
        let (store, directory) = store()
        defer { try? FileManager.default.removeItem(at: directory) }
        let facts = HonbakoLastSpreadStore.Facts(paired: true, rightToLeft: false, readingFraction: 0.5, pageCount: 25,
            viewportWidth: 1314, viewportHeight: 924, paper: HonbakoLastSpreadStore.name(of: .white))
        let earlier = [print(CGSize(width: 1000, height: 1500)), print(CGSize(width: 1200, height: 1500)),
                       print(CGSize(width: 1400, height: 1500))]
        store.keep(print(CGSize(width: 2628, height: 1848)), earlierPages: earlier, facts: facts, for: "a")
        await store.flush()
        #expect(store.facts(for: "a")?.earlierPages == 3)
        let pages = await store.earlierPages(for: "a", count: 3)
        #expect(pages.count == 3)
        for (page, original) in zip(pages, earlier) {
            let image = try #require(page.cgImage)
            #expect(max(image.width, image.height) == Int(HonbakoLastSpreadStore.earlierPagePixelSize))
            #expect(abs(Double(image.width) / Double(image.height) - original.size.width / original.size.height) < 0.01)
        }
        store.keep(print(CGSize(width: 2628, height: 1848)), facts: facts, for: "a")
        await store.flush()
        #expect(store.facts(for: "a")?.earlierPages == 3)
        #expect(await store.earlierPages(for: "a", count: 3).count == 3)
        var moved = facts
        moved.readingFraction = 0.6
        store.keep(print(CGSize(width: 2628, height: 1848)), facts: moved, for: "a")
        await store.flush()
        #expect(store.facts(for: "a")?.earlierPages == 0)
        #expect(await store.earlierPages(for: "a", count: 3).isEmpty)
        let left = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(!left.contains { $0.contains("-p") })
    }

    @Test("Pictures read while a book is being kept at another place are never taken for the place they were asked for")
    func readsWhileKeeping() async throws {
        let (store, directory) = store()
        defer { try? FileManager.default.removeItem(at: directory) }
        func width(at place: Int) -> Int { 300 + 20 * place }
        func keep(at place: Int) {
            var facts = HonbakoLastSpreadStore.Facts(paired: true, rightToLeft: false, readingFraction: Double(place) / 100, pageCount: 100,
                viewportWidth: 1314, viewportHeight: 924, paper: HonbakoLastSpreadStore.name(of: .white))
            facts.chapterKey = "one"
            facts.page = place
            store.keep(print(CGSize(width: 1200, height: 800)),
                       earlierPages: Array(repeating: print(CGSize(width: width(at: place), height: 600)), count: 12), facts: facts, for: "a")
        }
        func shown(at place: Int) -> Bool { store.facts(for: "a")?.shows(chapterKey: "one", page: place) == true }
        keep(at: 1)
        await store.flush()
        for place in 2...8 {
            keep(at: place)
            let deadline = ContinuousClock.now.advanced(by: .seconds(10))
            var isKept = false
            while !isKept, ContinuousClock.now < deadline {
                isKept = shown(at: place)
                guard let read = await store.earlierPages(for: "a") else { continue }
                let page = try #require(read.facts.page)
                #expect(read.pages.count == 12 && read.pages.allSatisfy { $0.cgImage?.width == width(at: page) }, "Read as place \(page)'s")
            }
            try #require(isKept)
            #expect(await store.earlierPages(for: "a")?.facts.page == place)
        }
    }

    @Test("Kept again at the same place, a book's prints can be used all the while")
    func samePlaceStaysUsable() {
        var facts = HonbakoLastSpreadStore.Facts(paired: true, rightToLeft: false, readingFraction: 0.5, pageCount: 25,
            viewportWidth: 1314, viewportHeight: 924, paper: HonbakoLastSpreadStore.name(of: .white), earlierPages: 3)
        facts.chapterKey = "one"
        facts.page = 12
        var again = facts
        again.earlierPages = 9
        again.finished = true
        #expect(facts.sharesPages(with: again), "The same pages, however many are kept before them")
        var turned = facts
        turned.viewportWidth = 924
        var further = facts
        further.page = 14
        var other = facts
        other.chapterKey = "two"
        for kept in [turned, further, other] { #expect(!facts.sharesPages(with: kept)) }
    }

    @Test("A blank leaf is kept as the reader's paper, not as black")
    func blankLeafKeepsItsPaper() async throws {
        let (store, directory) = store()
        defer { try? FileManager.default.removeItem(at: directory) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let blank = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60), format: format).image { _ in }
        for paper in [UIColor.white, UIColor(red: 0.1, green: 0.12, blue: 0.2, alpha: 1)] {
            let facts = HonbakoLastSpreadStore.Facts(paired: true, rightToLeft: false, readingFraction: 0.5, pageCount: 25,
                viewportWidth: 1314, viewportHeight: 924, paper: HonbakoLastSpreadStore.name(of: paper))
            store.keep(print(CGSize(width: 262, height: 184)), earlierPages: [blank], facts: facts, for: "blank")
            await store.flush()
            let page = try #require(await store.earlierPages(for: "blank", count: 1).first?.cgImage)
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(page, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let name = String(format: "%02x%02x%02x", pixel[0], pixel[1], pixel[2])
            let wanted = HonbakoLastSpreadStore.name(of: paper)
            for k in 0..<3 {
                let at = { (text: String) in Int(text.dropFirst(k * 2).prefix(2), radix: 16)! }
                #expect(abs(at(name) - at(wanted)) <= 4, "\(name), wanted \(wanted)")
            }
        }
    }

    @Test("A kept print is used only for the screen, the direction and the paper it was made for")
    func fitsOnlyItsOwnShape() {
        let facts = HonbakoLastSpreadStore.Facts(paired: true, rightToLeft: false, readingFraction: 0.2, pageCount: nil,
            viewportWidth: 1314, viewportHeight: 924, paper: HonbakoLastSpreadStore.name(of: .white))
        let landscape = CGSize(width: 1314, height: 924)
        #expect(facts.fits(paired: true, rightToLeft: false, viewport: landscape, paper: .white))
        #expect(!facts.fits(paired: false, rightToLeft: false, viewport: landscape, paper: .white))
        #expect(!facts.fits(paired: true, rightToLeft: true, viewport: landscape, paper: .white))
        #expect(!facts.fits(paired: true, rightToLeft: false, viewport: CGSize(width: 905, height: 1316), paper: .white))
        var text = facts
        text.textLayout = "paged"
        #expect(text.fits(paired: true, rightToLeft: false, viewport: landscape, paper: .white, textLayout: "paged"))
        #expect(!text.fits(paired: true, rightToLeft: false, viewport: landscape, paper: .white, textLayout: "sentence"),
                "Pages are not what a text read sentence by sentence opens to")
        #expect(!facts.fits(paired: true, rightToLeft: false, viewport: landscape, paper: UIColor(white: 0.1, alpha: 1)))
        #expect(HonbakoLastSpreadStore.name(of: .white) == "ffffff")
        #expect(HonbakoLastSpreadStore.name(of: UIColor(white: 1, alpha: 1)) == "ffffff")
        #expect(HonbakoLastSpreadStore.name(of: UIColor(cgColor: CGColor(gray: 1, alpha: 1))) == "ffffff")
        #expect(facts.fits(paired: true, rightToLeft: false, viewport: landscape, paper: UIColor(white: 0.985, alpha: 1)))
        var odd = facts
        odd.paper = "paper"
        #expect(!odd.fits(paired: true, rightToLeft: false, viewport: landscape, paper: .white))
    }
}
