import UIKit

extension UIVisualEffectView {
    var showsGlass: Bool {
        if #available(iOS 26.0, *) { effect is UIGlassEffect } else { effect is UIBlurEffect }
    }

    var glassTint: UIColor? {
        if #available(iOS 26.0, *) { (effect as? UIGlassEffect)?.tintColor } else { contentView.backgroundColor }
    }

    var answersFinger: Bool {
        if #available(iOS 26.0, *) { (effect as? UIGlassEffect)?.isInteractive == true } else { true }
    }
}
