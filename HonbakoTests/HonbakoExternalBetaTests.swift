@testable import Honbako
import Foundation
import Testing

@MainActor
@Suite(.serialized, .enabled(if: HonbakoSourceScope.externalSourcesEnabled))
struct HonbakoExternalBetaTests {
    @Test("Explicit external beta does not enable the private Pro override")
    func externalBetaKeepsProOverrideOff() {
        #expect(!HonbakoProStore.personalFeaturesEnabled)
    }
}
