import Combine

@MainActor
final class HonbakoGridOpeningState: ObservableObject {
    @Published var bookID: String?
    @Published var chapterKey: String?
    @Published var heldSeriesID: String? {
        didSet { if heldSeriesID == nil { liftedSeriesID = nil } }
    }
    @Published private(set) var liftedSeriesID: String?
    func liftSeries() { liftedSeriesID = heldSeriesID }
    @Published var returningBookID: String?
    @Published var returnRequest = 0
    @Published var inboxRequested = false
    private(set) var returnLayoutComplete = false
    private(set) var isPreparingReturn = false
    var isAtRest: Bool { bookID == nil && heldSeriesID == nil }

    func beginReturnPreparation() {
        isPreparingReturn = true
        returnLayoutComplete = false
    }

    func finishReturnPreparation() {
        isPreparingReturn = false
        returningBookID = nil
    }

    func prepareReturn(to bookID: String) {
        returningBookID = bookID
        returnLayoutComplete = false
        returnRequest &+= 1
    }

    func finishReturnLayout(request: Int) {
        guard request == returnRequest else { return }
        returnLayoutComplete = true
    }
}
