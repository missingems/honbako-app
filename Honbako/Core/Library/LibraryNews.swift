import Foundation

extension Notification.Name {
    static let shelfChanged = Self("Honbako.Shelf")
    static let booksAdded = Self("Honbako.Shelf.Added"), booksRemoved = Self("Honbako.Shelf.Removed")
    static let tagsChanged = Self("Honbako.Tags")

    static let readingChanged = Self("Honbako.Reading")
    static let chaptersRead = Self("Honbako.Reading.Read"), chaptersUnread = Self("Honbako.Reading.Unread")
    static let pageReached = Self("Honbako.Reading.Page")

    static let sourcesChanged = Self("Honbako.Sources")
    static let sourceArrived = Self("Honbako.Sources.Arrived"), sourceLeft = Self("Honbako.Sources.Left")

    static let readerReadingMode = Self("Reader.readingMode")
    static let readerOrientation = Self("Reader.orientation")
}
