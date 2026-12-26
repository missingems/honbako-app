@testable import Honbako
import Foundation
import Testing

struct HonbakoWelcomeGateTests {
    @Test("Normal installs see the welcome once, including existing installs without the new completion key")
    func firstPresentation() {
        #expect(HonbakoWelcomeGate.shouldPresent(completedVersion: 0, environment: [:]))
        #expect(HonbakoWelcomeGate.currentVersion == 2)
        #expect(!HonbakoWelcomeGate.shouldPresent(completedVersion: 1, environment: [:]))
        #expect(!HonbakoWelcomeGate.shouldPresent(completedVersion: HonbakoWelcomeGate.currentVersion, environment: [:]))
        #expect(!HonbakoWelcomeGate.shouldPresent(completedVersion: HonbakoWelcomeGate.currentVersion + 1, environment: [:]))
    }

    @Test("A fresh installation shows the intro after its local completion record is removed")
    func reinstallRestartsWelcome() {
        #expect(!HonbakoWelcomeGate.shouldPresent(completedVersion: 2, environment: [:]))
        #expect(HonbakoWelcomeGate.shouldPresent(completedVersion: 0, environment: [:]))
    }

    @Test("Test hosts never acquire a blocking welcome presentation")
    func testHostSuppression() {
        #expect(!HonbakoWelcomeGate.shouldPresent(completedVersion: 0,
            environment: ["XCTestConfigurationFilePath": "/fixture.xctestconfiguration"]))
    }

    @Test("Finishing records the current version without lowering a newer one")
    func completionVersion() {
        #expect(HonbakoWelcomeGate.completionVersion(from: 0) == HonbakoWelcomeGate.currentVersion)
        #expect(HonbakoWelcomeGate.completionVersion(from: 7) == 7)
    }
}
