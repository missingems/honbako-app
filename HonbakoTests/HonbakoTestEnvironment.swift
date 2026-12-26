import Foundation

@objc(HonbakoTestEnvironment)
final class HonbakoTestEnvironment: NSObject {
    override init() {
        super.init()
        let defaults = UserDefaults.standard
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["Reader.pagedPageOffset"] = false
        defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }
}
