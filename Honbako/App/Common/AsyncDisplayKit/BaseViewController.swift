import AsyncDisplayKit
import UIKit

class BaseViewController: ASDKViewController<ASDisplayNode> {
    override init() { super.init(node: .init()) }
    override init(node screen: ASDisplayNode) { super.init(node: screen) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    func buildScreen() {}

    override func viewDidLoad() {
        super.viewDidLoad()
        buildScreen()
    }
}
