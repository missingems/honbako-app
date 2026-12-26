import SwiftUI
import UIKit

@MainActor
enum ReaderRotation {
    private static var wanted: UIInterfaceOrientationMask?

    static func allowed(in window: UIWindow?) -> UIInterfaceOrientationMask {
        wanted ?? (window?.traitCollection.userInterfaceIdiom == .pad ? .all : .allButUpsideDown)
    }

    static func hold(to mask: UIInterfaceOrientationMask?) {
        guard mask != wanted else { return }
        wanted = mask
        for screen in Set([AppFront.window?.rootViewController, AppFront.top].compactMap(\.self)) {
            screen.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }
}
