import SwiftUI

enum HonbakoAppTab: String, Hashable, CaseIterable {
    case library
    case notifications
    case settings

    var title: LocalizedStringKey {
        switch self {
        case .library: "Library"
        case .notifications: "Notifications"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .library: "books.vertical"
        case .notifications: "bell"
        case .settings: "gearshape"
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .library: "Honbako.Library.Home"
        case .notifications: "Honbako.Library.Notifications"
        case .settings: "Honbako.Library.Settings"
        }
    }
}

@MainActor
final class HonbakoTabRouter: ObservableObject {
    @Published private(set) var selection: HonbakoAppTab = .library
    @Published private(set) var libraryResets = 0

    func choose(_ tab: HonbakoAppTab) {
        if tab != selection {
            selection = tab
        } else if tab == .library {
            libraryResets += 1
        }
    }

    func show(_ tab: HonbakoAppTab) {
        if selection != tab { selection = tab }
    }

    func bookWillOpen() { show(.library) }

    var allowsApprovalPrompt: Bool { selection == .library }
}
