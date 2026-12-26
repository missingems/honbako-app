import UIKit

class NavigationController: UINavigationController {
    private var assignedTabBarItem: UITabBarItem?

    override var tabBarItem: UITabBarItem! {
        get { assignedTabBarItem ?? super.tabBarItem }
        set { assignedTabBarItem = newValue }
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        guard Choices.readsInPrivate.value else { return .default }
        return traitCollection.userInterfaceStyle == .dark ? .lightContent : .darkContent
    }
}
