@testable import Honbako
import CoreData
import Foundation
import HonbakoKit
import Testing

struct HonbakoWidgetTests {
    @Test("Resume URLs preserve source keys, Unicode and encoded manga paths")
    func resumeRoutes() throws {
        let book = HonbakoWidgetSnapshot.Book(sourceID: "server.local", mangaID: "日本語/a?b#c%20", title: "Example")
        let url = try #require(book.resumeURL)
        let target = try #require(HonbakoWidgetSnapshot.resumeTarget(from: url))
        #expect(target.source == book.sourceID)
        #expect(target.manga == book.mangaID)
        #expect(HonbakoWidgetSnapshot.resumeTarget(from: URL(string: "honbako://widget/resume?source=a&source=b&manga=c")!) == nil)
        #expect(HonbakoWidgetSnapshot.resumeTarget(from: URL(string: "https://widget/resume?source=a&manga=c")!) == nil)
    }

    @Test("A New Chapters row carries its chapter through the URL, and a resume URL carries none")
    func chapterRoutes() throws {
        var book = HonbakoWidgetSnapshot.Book(sourceID: "server.local", mangaID: "日本語/a?b#c%20", title: "Example")
        #expect(book.chapterURL == book.resumeURL)
        let plain = try #require(book.resumeURL)
        #expect(try #require(HonbakoWidgetSnapshot.resumeTarget(from: plain)).chapter == nil)
        book.chapterKey = "第3話/x?y=1&z#%20"
        #expect(book.resumeURL == plain)
        let chapterURL = try #require(book.chapterURL)
        let target = try #require(HonbakoWidgetSnapshot.resumeTarget(from: chapterURL))
        #expect(target.source == book.sourceID)
        #expect(target.manga == book.mangaID)
        #expect(target.chapter == book.chapterKey)
        let twice = try #require(HonbakoWidgetSnapshot.resumeTarget(from: URL(string: "honbako://widget/resume?source=a&manga=c&chapter=1&chapter=2")!))
        #expect(twice.chapter == nil && twice.manga == "c")
        #expect(HonbakoWidgetSnapshot.resumeTarget(from: URL(string: "honbako://widget/resume?source=a&manga=c&chapter=")!)?.chapter == nil)
        let legacy = Data(#"{"sourceID":"s","mangaID":"m","title":"T","updateCount":2}"#.utf8)
        #expect(try JSONDecoder().decode(HonbakoWidgetSnapshot.Book.self, from: legacy).chapterKey == nil)
    }

    @MainActor
    @Test("A series on a widget wears the cover of the volume last read, as on the shelf")
    func volumeCover() throws {
        try withContractStore { store in
            let source = KomgaSource.sourceKeyPrefix + ".widget-test"
            for (name, volumes) in [("many", 3), ("single", 1)] {
                let series = store.series(StoreContract.series(source, name), inLibrary: true)
                for volume in 1...volumes {
                    let id = StoreContract.chapter(source, name, "v\(volume)")
                    let row = store.chapter(id, volume: Float(volume), series: series)
                    guard volume < 3 else { continue }
                    store.history(id, progress: 4, date: Date(timeIntervalSince1970: 1_700_000_000 + Double(volume * 100 + volumes)), chapter: row)
                }
            }
            try store.save()
            let (snapshot, covers) = try HonbakoWidgetPublisher.capture(context: store.context, now: .now, proExpiry: nil)
            #expect(snapshot.resume?.mangaID == "many")
            #expect(covers.map(\.coverVolume?.key) == ["v2", nil], "The other book is on the shelf widget")
            store.context.delete(try #require(store.context.book(StoreContract.series(source, "many")).row))
            try store.context.fetch(BookmarkRow.everyRow()).filter { $0.mangaId == "many" }.forEach(store.context.delete)
            try store.save()
            let single = try HonbakoWidgetPublisher.capture(context: store.context, now: .now, proExpiry: nil)
            #expect(single.0.resume?.mangaID == "single")
            #expect(single.1.count == 1 && single.1.first?.coverVolume == nil, "One volume wears its series' own cover")
        }
    }

    @MainActor
    @Test("A series kept in chapters wears its own cover on a widget, not that of the chapter last read")
    func chapterCover() throws {
        try withContractStore { store in
            let source = KomgaSource.sourceKeyPrefix + ".widget-test"
            let series = store.series(StoreContract.series(source, "many"), inLibrary: true)
            for number in 1...3 {
                let id = StoreContract.chapter(source, "many", "c\(number)")
                let row = store.chapter(id, volume: Float(number), series: series)
                row.title = "Chapter \(number)"
                if number == 2 { store.history(id, progress: 4, date: .now, chapter: row) }
            }
            try store.save()
            let (snapshot, covers) = try HonbakoWidgetPublisher.capture(context: store.context, now: .now, proExpiry: nil)
            #expect(snapshot.resume?.chapter == "Ch. 2")
            #expect(covers.count == 1 && covers.first?.coverVolume == nil)
        }
    }

    @MainActor
    @Test("The shelf starts with the book read last, then new chapters with Pro, then the rest by when they were read")
    func shelfOrder() throws {
        try withContractStore { store in
            let source = "widget.shelf"
            for (day, name) in ["oldest", "older", "last"].enumerated() {
                let series = store.series(StoreContract.series(source, name), inLibrary: true)
                let id = StoreContract.chapter(source, name, "c1")
                let row = store.chapter(id, volume: 1, series: series)
                store.history(id, progress: 4, date: Date(timeIntervalSince1970: 1_700_000_000 + Double(day * 86_400)), chapter: row)
            }
            _ = store.series(StoreContract.series(source, "unread"), inLibrary: true)
            _ = store.series(StoreContract.series(source, "elsewhere"), inLibrary: false)
            let oldest = try #require(store.context.book(StoreContract.series(source, "oldest")).row)
            for number in 2...3 {
                let row = store.chapter(StoreContract.chapter(source, "oldest", "c\(number)"), volume: Float(number), series: oldest)
                let new = NewChapterRow(context: store.context)
                (new.sourceId, new.mangaId, new.chapterId, new.chapter) = (source, "oldest", "c\(number)", row)
                (new.date, new.viewed) = (.now, false)
            }
            try store.save()
            let free = try HonbakoWidgetPublisher.capture(context: store.context, now: .now, proExpiry: nil)
            #expect(free.0.shelf?.map(\.mangaID) == ["last", "older", "oldest", "unread"])
            #expect(free.0.shelf?.allSatisfy { $0.updateCount == 0 } == true)
            #expect(free.0.shelf?.first?.id == free.0.resume?.id)
            #expect(Set(free.1.map(\.id.mangaKey)) == ["last", "older", "oldest", "unread"] && free.1.count == 4)
            let pro = try HonbakoWidgetPublisher.capture(context: store.context, now: .now, proExpiry: .distantFuture)
            #expect(pro.0.shelf?.map(\.mangaID) == ["last", "oldest", "older", "unread"])
            #expect(pro.0.shelf?.map(\.updateCount) == [0, 2, 0, 0])
            #expect(pro.0.updates.map(\.mangaID) == ["oldest"])
        }
    }

    @Test("What the widgets had before there was a shelf still opens, and a lapsed Pro takes the counts off it")
    func shelfSnapshots() throws {
        var snapshot = HonbakoWidgetSnapshot.preview
        let kept = snapshot.shelf?.map(\.id)
        snapshot.proExpiresAt = nil
        let locked = snapshot.removingLockedData(at: .now)
        #expect(locked.shelf?.map(\.id) == kept && locked.shelf?.allSatisfy { $0.updateCount == 0 } == true)
        var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any])
        #expect(fields.removeValue(forKey: "shelf") != nil)
        let legacy = try JSONDecoder().decode(HonbakoWidgetSnapshot.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(legacy.shelf == nil && legacy.resume == snapshot.resume)
    }

    @Test("Pro widgets stay unlocked for three days past expiry, then hide history and updates")
    func proExpiry() {
        let date = Date.now
        let grace = HonbakoWidgetSnapshot.proGracePeriod
        #expect(grace == 3 * 86_400)
        var snapshot = HonbakoWidgetSnapshot.preview
        snapshot.proExpiresAt = date
        #expect(snapshot.hasPro(at: date.addingTimeInterval(-1)))
        #expect(snapshot.hasPro(at: date))
        #expect(snapshot.hasPro(at: date.addingTimeInterval(grace - 1)))
        #expect(snapshot.removingLockedData(at: date.addingTimeInterval(grace - 1)) == snapshot)
        #expect(!snapshot.hasPro(at: date.addingTimeInterval(grace)))
        let locked = snapshot.removingLockedData(at: date.addingTimeInterval(grace))
        #expect(locked.resume == snapshot.resume)
        #expect(locked.updates.isEmpty)
        #expect(locked.readingDays.isEmpty)
        snapshot.proExpiresAt = nil
        #expect(!snapshot.hasPro(at: date))
        snapshot.proExpiresAt = .distantFuture
        #expect(snapshot.hasPro(at: date))
        #expect(snapshot.proLockDate == nil)
    }

    @Test("The lock is scheduled at the end of the grace window, not at expiry")
    func timelineBoundaries() throws {
        let now = Date.now
        var snapshot = HonbakoWidgetSnapshot.preview
        let expiry = now.addingTimeInterval(10 * 86400)
        let lock = expiry.addingTimeInterval(HonbakoWidgetSnapshot.proGracePeriod)
        snapshot.proExpiresAt = expiry
        let dates = snapshot.timelineDates(now: now)
        #expect(dates.first == now)
        #expect(!dates.contains(expiry))
        #expect(dates.contains(lock))
        #expect(dates == dates.sorted())
        #expect(dates.count == 9)
        #expect(!snapshot.removingLockedData(at: expiry).readingDays.isEmpty)
        #expect(snapshot.removingLockedData(at: lock).readingDays.isEmpty)
        snapshot.proExpiresAt = now.addingTimeInterval(-86400)
        #expect(snapshot.timelineDates(now: now).contains(now.addingTimeInterval(2 * 86400)))
        snapshot.proExpiresAt = now.addingTimeInterval(-4 * 86400)
        #expect(snapshot.timelineDates(now: now).count == 8)
        #expect(snapshot.timelineDates(now: now, midnights: false) == [now], "A shelf looks the same every day")
    }

    @Test("A cached claim keeps widget access through the grace window only")
    func cachedClaimGrace() {
        let now = Date.now
        let product = HonbakoProStore.productID
        let lapsed = HonbakoProEntitlement(productID: product, expirationDate: now.addingTimeInterval(-3600),
                                           revocationDate: nil, verifiedAt: now.addingTimeInterval(-86400))
        #expect(HonbakoProStore.widgetAccessExpiration(for: lapsed, at: now) == lapsed.expirationDate)
        #expect(HonbakoProStore.widgetAccessExpiration(for: lapsed, at: now.addingTimeInterval(4 * 86400)) == nil)
        let revoked = HonbakoProEntitlement(productID: product, expirationDate: now.addingTimeInterval(3600),
                                            revocationDate: now, verifiedAt: now.addingTimeInterval(-86400))
        #expect(HonbakoProStore.widgetAccessExpiration(for: revoked, at: now) == nil)
        let stale = HonbakoProEntitlement(productID: product, expirationDate: now.addingTimeInterval(-3600),
                                          revocationDate: nil, verifiedAt: now.addingTimeInterval(-40 * 86400))
        #expect(HonbakoProStore.widgetAccessExpiration(for: stale, at: now) == nil)
    }

    @Test("Reading sessions split at local midnight and reject negative or future time")
    func readingDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let midnight = Date(timeIntervalSince1970: 1_700_006_400)
        let today = calendar.startOfDay(for: midnight)
        let now = today.addingTimeInterval(1800)
        let days = HonbakoWidgetSnapshot.readingDays(sessions: [
            (today.addingTimeInterval(-600), today.addingTimeInterval(600)),
            (today.addingTimeInterval(900), now.addingTimeInterval(300)),
            (now, today)
        ], now: now, calendar: calendar)
        let snapshot = HonbakoWidgetSnapshot(generatedAt: now, resume: nil, updates: [], readingDays: days)
        #expect(snapshot.secondsRead(on: now, calendar: calendar) == 1500)
        #expect(snapshot.secondsRead(on: today.addingTimeInterval(-1), calendar: calendar) == 600)
        #expect(days.count == 7)
    }

    @Test("Shared snapshots fail safely and cover names cannot escape the cover folder")
    func sharedFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(HonbakoWidgetSnapshot.read(from: directory) == .empty)
        let snapshot = HonbakoWidgetSnapshot.preview
        try JSONEncoder().encode(snapshot).write(to: directory.appendingPathComponent(HonbakoWidgetSnapshot.fileName))
        #expect(HonbakoWidgetSnapshot.read(from: directory) == snapshot)
        #expect(HonbakoWidgetSnapshot.coverURL(file: "../private.jpg", directory: directory) == nil)
        #expect(HonbakoWidgetSnapshot.coverURL(file: "nested/cover.jpg", directory: directory) == nil)
        #expect(HonbakoWidgetSnapshot.coverURL(file: "safe.jpg", directory: directory)?.lastPathComponent == "safe.jpg")
    }

    @Test("Capture uses real saved-library history and excludes viewed, read and removed updates")
    @MainActor
    func capture() throws {
        let model = try #require(NSManagedObjectModel.mergedModel(from: [Bundle(for: LibraryDatabase.self)])?.copy() as? NSManagedObjectModel)
        for entity in model.entities { entity.properties = entity.properties.filter { !($0 is NSDerivedAttributeDescription) } }
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("widget-capture-\(UUID().uuidString).sqlite")
        let store = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: file)
        defer {
            try? coordinator.remove(store)
            for ending in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + ending) }
        }
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        let manga = SeriesRow(context: context)
        manga.id = "example"; manga.sourceId = "local"; manga.title = "Our Manga"
        let library = ShelfRow(context: context)
        library.manga = manga
        let chapter = ChapterRow(context: context)
        chapter.id = "1"; chapter.sourceId = "local"; chapter.mangaId = "example"; chapter.manga = manga
        chapter.chapter = 1
        let history = BookmarkRow(context: context)
        history.sourceId = "local"; history.mangaId = "example"; history.chapterId = "1"
        history.chapter = chapter; history.dateRead = .now; history.progress = 7; history.total = 20
        let update = NewChapterRow(context: context)
        update.chapter = chapter; update.sourceId = "local"; update.mangaId = "example"; update.chapterId = "1"; update.date = .now
        let now = Date.now
        let free = try HonbakoWidgetPublisher.capture(context: context, now: now, proExpiry: nil).0
        #expect(free.resume?.title == "Our Manga")
        #expect(free.resume?.page == 7)
        #expect(free.updates.isEmpty)
        let pro = try HonbakoWidgetPublisher.capture(context: context, now: now, proExpiry: now.addingTimeInterval(3600)).0
        #expect(pro.updates.count == 1)
        #expect(pro.updates.first?.chapterKey == "1")
        chapter.sourceOrder = 2
        var later: [NSManagedObject] = []
        for (key, order) in [("3", Int16(0)), ("2", Int16(1))] {
            let next = ChapterRow(context: context)
            next.id = key; next.sourceId = "local"; next.mangaId = "example"; next.manga = manga; next.sourceOrder = order
            let record = NewChapterRow(context: context)
            record.chapter = next; record.sourceId = "local"; record.mangaId = "example"; record.chapterId = key
            record.date = now.addingTimeInterval(order == 0 ? 20 : 10)
            later += [next, record]
        }
        update.viewed = true
        let several = try HonbakoWidgetPublisher.capture(context: context, now: now, proExpiry: now.addingTimeInterval(3600)).0
        #expect(several.updates.first?.updateCount == 2)
        #expect(several.updates.first?.chapterKey == "2")
        #expect(several.updates.first?.chapterURL.flatMap(HonbakoWidgetSnapshot.resumeTarget(from:))?.chapter == "2")
        later.forEach(context.delete)
        update.viewed = false
        update.viewed = true
        #expect(try HonbakoWidgetPublisher.capture(context: context, now: now, proExpiry: now.addingTimeInterval(3600)).0.updates.isEmpty)
        update.viewed = false
        history.completed = true
        #expect(try HonbakoWidgetPublisher.capture(context: context, now: now, proExpiry: now.addingTimeInterval(3600)).0.updates.isEmpty)
        context.delete(library)
        let removed = try HonbakoWidgetPublisher.capture(context: context, now: now, proExpiry: nil).0
        #expect(removed.resume == nil)
    }
}
