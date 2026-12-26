@testable import Honbako
import Testing

@MainActor
@Suite("Tab routing")
struct HonbakoTabRouterTests {
    @Test("The app starts on Library, and the bar lists Library, Notifications, Settings; search is in Library")
    func order() {
        #expect(HonbakoTabRouter().selection == .library)
        #expect(HonbakoAppTab.allCases == [.library, .notifications, .settings])
    }

    @Test("Every tab has a symbol and its own identifier; the two moved from the title row keep theirs")
    func labels() {
        #expect(HonbakoAppTab.allCases.allSatisfy { !$0.systemImage.isEmpty })
        #expect(Set(HonbakoAppTab.allCases.map(\.accessibilityIdentifier)).count == HonbakoAppTab.allCases.count)
        #expect(HonbakoAppTab.notifications.accessibilityIdentifier == "Honbako.Library.Notifications")
        #expect(HonbakoAppTab.settings.accessibilityIdentifier == "Honbako.Library.Settings")
    }

    @Test("Choosing another tab shows it without resetting the shelf")
    func choosing() {
        let router = HonbakoTabRouter()
        router.choose(.settings)
        #expect(router.selection == .settings)
        router.choose(.library)
        #expect(router.selection == .library)
        #expect(router.libraryResets == 0, "Coming back from another tab leaves the shelf where it was")
    }

    @Test("Choosing Library while it is showing asks the shelf to reset, each time")
    func reselectingLibrary() {
        let router = HonbakoTabRouter()
        router.choose(.library)
        router.choose(.library)
        #expect(router.libraryResets == 2)
        #expect(router.selection == .library)
    }

    @Test("Choosing any other tab again does nothing")
    func reselectingOthers() {
        let router = HonbakoTabRouter()
        for tab in [HonbakoAppTab.notifications, .settings] {
            router.choose(tab)
            router.choose(tab)
            #expect(router.selection == tab)
        }
        #expect(router.libraryResets == 0)
    }

    @Test("A request from the app shows the tab and never counts as a reset")
    func requests() {
        let router = HonbakoTabRouter()
        router.show(.library)
        #expect(router.libraryResets == 0)
        router.show(.notifications)
        #expect(router.selection == .notifications)
        router.show(.settings)
        #expect(router.selection == .settings)
    }

    @Test("A book opening from any tab puts the shelf underneath", arguments: HonbakoAppTab.allCases)
    func bookOpening(from tab: HonbakoAppTab) {
        let router = HonbakoTabRouter()
        router.show(tab)
        router.bookWillOpen()
        #expect(router.selection == .library)
        #expect(router.libraryResets == 0, "The shelf keeps its place for the book to close onto")
    }

    @Test("The approval sheet only comes up over Library", arguments: HonbakoAppTab.allCases)
    func approvals(on tab: HonbakoAppTab) {
        let router = HonbakoTabRouter()
        router.show(tab)
        #expect(router.allowsApprovalPrompt == (tab == .library))
    }
}
