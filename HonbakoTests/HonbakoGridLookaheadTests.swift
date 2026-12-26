@testable import Honbako
import CoreGraphics
import HonbakoKit
import Testing

@MainActor
@Suite("Covers ahead of the scroll") struct HonbakoGridLookaheadTests {
    @MainActor private final class Asked {
        var windows: [[String]] = []
    }

    private static func books(_ keys: Range<Int>) -> [HonbakoBook] {
        keys.map { HonbakoBook(manga: .init(sourceKey: "a", key: "\($0)", title: "Book \($0)")) }
    }

    private func list(_ asked: Asked) -> HonbakoCoversAhead {
        HonbakoCoversAhead { asked.windows.append($0.map(\.manga.key)) }
    }

    private func grid(_ asked: Asked) -> HonbakoGridLookahead { HonbakoGridLookahead(covers: list(asked)) }

    private func settle() async { for _ in 0..<5 { await Task.yield() } }

    @Test("Two screens ahead, nearest first, then the screen the row came in from")
    func window() {
        #expect(HonbakoGridLookahead.window(at: 5, of: 100, screenful: 3, goesBack: false) == [6, 7, 8, 9, 10, 11, 5, 4, 3])
        #expect(HonbakoGridLookahead.window(at: 50, of: 100, screenful: 3, goesBack: true) == [49, 48, 47, 46, 45, 44, 50, 51, 52])
        #expect(HonbakoGridLookahead.window(at: 0, of: 100, screenful: 2, goesBack: false) == [1, 2, 3, 4, 0], "Nothing before the first")
        #expect(HonbakoGridLookahead.window(at: 98, of: 100, screenful: 2, goesBack: false) == [99, 98, 97], "Nothing past the last")
        #expect(HonbakoGridLookahead.window(at: 3, of: 3, screenful: 2, goesBack: false).isEmpty)
    }

    @Test("Asked once for a row, and the other way when the grid turns round")
    func oncePerRow() async {
        let asked = Asked(), grid = grid(asked), books = Self.books(0..<60)
        grid.show(books, columns: 2, screenful: 4, isOnTop: true)
        for index in 0..<4 { #expect(grid.appeared(books[index].id) == index) }
        await settle()
        #expect(asked.windows.count == 1, "The tiles of the first screen come at once")
        #expect(asked.windows.last == ["4", "5", "6", "7", "8", "9", "10", "11", "3", "2", "1", "0"])
        grid.appeared(books[4].id)
        await settle()
        #expect(asked.windows.count == 2)
        grid.appeared(books[5].id)
        await settle()
        #expect(asked.windows.count == 2, "The rest of a row changes nothing")
        for index in 30..<34 { grid.appeared(books[index].id) }
        await settle()
        grid.appeared(books[28].id)
        grid.appeared(books[29].id)
        await settle()
        #expect(asked.windows.last?.prefix(4) == ["28", "27", "26", "25"], "Upwards, nearest first")
    }

    @Test("A page that arrives while the grid stands at its end is looked into; another list starts over")
    func newBooks() async {
        let asked = Asked(), grid = grid(asked), first = Self.books(0..<10)
        grid.show(first, columns: 2, screenful: 4, isOnTop: true)
        for book in first { grid.appeared(book.id) }
        await settle()
        #expect(asked.windows.last?.contains("10") == false)
        grid.show(Self.books(0..<20), columns: 2, screenful: 4, isOnTop: true)
        await settle()
        #expect(asked.windows.last?.first == "10")
        let count = asked.windows.count
        grid.show(Self.books(0..<20), columns: 2, screenful: 4, isOnTop: true)
        await settle()
        #expect(asked.windows.count == count, "The same books again say nothing")
        grid.show(Self.books(40..<60), columns: 2, screenful: 4, isOnTop: true)
        await settle()
        #expect(asked.windows.count == count, "Nothing of the new list has come on screen yet")
        #expect(grid.appeared(first[0].id) == nil)
    }

    @Test("The shelf under a source leaves the list alone, whatever changes on it, and takes it back once it is on top")
    func onlyTheGridOnTop() async {
        let asked = Asked(), covers = list(asked)
        let shelf = HonbakoGridLookahead(covers: covers), source = HonbakoGridLookahead(covers: covers)
        let own = Self.books(0..<20), found = Self.books(40..<60)
        shelf.show(own, columns: 2, screenful: 2, isOnTop: true)
        shelf.appeared(own[1].id)
        await settle()
        #expect(asked.windows == [["2", "3", "4", "5", "1", "0"]])
        source.show(found, columns: 2, screenful: 2, isOnTop: true)
        source.appeared(found[1].id)
        shelf.show(own, columns: 2, screenful: 2, isOnTop: false)
        await settle()
        let wanted = ["42", "43", "44", "45", "41", "40"]
        #expect(asked.windows.count == 2 && asked.windows.last == wanted)
        let read = own.map { HonbakoBook(manga: $0.manga, isInLibrary: true, unreadChapterCount: 3) }
        shelf.show(read, columns: 2, screenful: 2, isOnTop: false)
        shelf.appeared(read[4].id)
        shelf.leave()
        await settle()
        #expect(asked.windows.count == 2 && asked.windows.last == wanted, "The source is still being scrolled")
        source.show(found, columns: 2, screenful: 2, isOnTop: false)
        shelf.show(read, columns: 2, screenful: 2, isOnTop: true)
        await settle()
        #expect(asked.windows.last == ["5", "6", "7", "8", "4", "3"], "From where the shelf stands")
    }

    @Test("While a book is open nothing is fetched for the grid; afterwards it goes on")
    func restsWhileReading() async {
        let asked = Asked(), grid = grid(asked), books = Self.books(0..<10)
        grid.show(books, columns: 2, screenful: 2, isOnTop: true)
        grid.appeared(books[9].id)
        await settle()
        #expect(asked.windows == [["9", "8"]])
        let opening = HonbakoGridOpeningState()
        #expect(opening.isAtRest)
        opening.bookID = "a:9"
        grid.show(books, columns: 2, screenful: 2, isOnTop: opening.isAtRest)
        await settle()
        #expect(asked.windows.count == 2 && asked.windows.last == [], "What was still wanted is let go of")
        grid.show(Self.books(0..<20), columns: 2, screenful: 2, isOnTop: opening.isAtRest)
        grid.appeared(Self.books(10..<11)[0].id)
        await settle()
        #expect(asked.windows.count == 2)
        opening.heldSeriesID = "a:9"
        opening.bookID = nil
        #expect(!opening.isAtRest, "Its series is still held up over the grid")
        opening.heldSeriesID = nil
        grid.show(Self.books(0..<20), columns: 2, screenful: 2, isOnTop: opening.isAtRest)
        await settle()
        #expect(asked.windows.count == 3 && asked.windows.last == ["11", "12", "13", "14", "10", "9"])
    }

    @Test("A grid that goes from the screen lets go of its covers, and asks again when its tiles are back")
    func leaves() async {
        let asked = Asked(), grid = grid(asked), books = Self.books(0..<10)
        grid.show(books, columns: 2, screenful: 2, isOnTop: true)
        grid.appeared(books[1].id)
        grid.leave()
        await settle()
        #expect(asked.windows.isEmpty)
        grid.appeared(books[1].id)
        await settle()
        grid.leave()
        grid.leave()
        await settle()
        #expect(asked.windows == [["2", "3", "4", "5", "1", "0"], []])
        for book in books.prefix(2) { grid.appeared(book.id) }
        await settle()
        #expect(asked.windows.count == 3 && asked.windows.last?.first == "2")
    }

    @Test("A screen's worth of tiles counts the row that is partly in view")
    func screenful() {
        let phone = HonbakoVolumeGridLayout(width: 402)
        #expect(phone.columns.count == 2 && phone.screenful(height: 780) == 6)
        let pad = HonbakoVolumeGridLayout(width: 1024)
        #expect(pad.screenful(height: 1300) == pad.columns.count * 5)
        #expect(phone.screenful(height: 0) == 2, "Never none")
    }
}
