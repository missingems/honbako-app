import UIKit

@MainActor
protocol HonbakoGridBookArtworkProviding: AnyObject {
    var coverArtwork: UIImage? { get }
    var bookPose: HonbakoGridBookPose { get }
    var renderedBookPose: HonbakoGridBookPose? { get }
    func ensurePrint()
    func beginBookTransition()
    func endBookTransition()
}

extension HonbakoGridBookArtworkProviding {
    var renderedBookPose: HonbakoGridBookPose? { bookPose }
    func ensurePrint() {}
    func beginBookTransition() {}
    func endBookTransition() {}
}
