import Testing
@testable import Honbako

struct HonbakoRevenueCatTests {
    private let key = ["HonbakoRevenueCatAPIKey": " appl_PublicKey123 "]

    @Test("RevenueCat runs purchases only with a public Apple SDK key, outside unit tests")
    func keyGatesRevenueCat() {
        #expect(HonbakoRevenueCat.apiKey(infoDictionary: key, environment: [:]) == "appl_PublicKey123")
        #expect(HonbakoRevenueCat.apiKey(infoDictionary: ["HonbakoRevenueCatAPIKey": ""], environment: [:]) == nil,
                "An empty build setting keeps StoreKit purchases")
        #expect(HonbakoRevenueCat.apiKey(infoDictionary: ["HonbakoRevenueCatAPIKey": "$(HONBAKO_REVENUECAT_API_KEY)"], environment: [:]) == nil)
        #expect(HonbakoRevenueCat.apiKey(infoDictionary: ["HonbakoRevenueCatAPIKey": "sk_secret"], environment: [:]) == nil,
                "A secret key never ships in the app")
        #expect(HonbakoRevenueCat.apiKey(infoDictionary: nil, environment: [:]) == nil)
        #expect(HonbakoRevenueCat.apiKey(infoDictionary: key, environment: ["XCTestConfigurationFilePath": "/tmp/x"]) == nil,
                "Unit tests keep StoreKit test sessions")
    }

    @Test("A TestFlight or sandbox purchase doesn't count as Pro in an App Store build")
    func testPurchasesDontCountOnTheAppStore() {
        #expect(!HonbakoRevenueCat.counts(isSandbox: true, storeIsProduction: true))
        #expect(HonbakoRevenueCat.counts(isSandbox: true, storeIsProduction: false), "TestFlight keeps its own test purchases")
        #expect(HonbakoRevenueCat.counts(isSandbox: false, storeIsProduction: true))
        #expect(HonbakoRevenueCat.counts(isSandbox: false, storeIsProduction: false))
    }
}
