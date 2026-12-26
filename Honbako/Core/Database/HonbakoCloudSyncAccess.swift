import Foundation

enum HonbakoCloudSyncAccess {
    static let keptKey = "Honbako.iCloud.KeepsFreeSync.v1"
    static let decidedKey = "Honbako.iCloud.ProGate.v1"

    static func isAllowed(defaults: UserDefaults = .standard, hasPro: Bool = HonbakoProStore.cachedHasPro) -> Bool {
        hasPro || defaults.bool(forKey: keptKey)
    }

    static func settle(in defaults: UserDefaults, hadHonbako: Bool, cloudNote: Bool) {
        if !defaults.bool(forKey: decidedKey) {
            defaults.set(true, forKey: decidedKey)
            if hadHonbako { defaults.set(true, forKey: keptKey) }
        }
        if cloudNote { defaults.set(true, forKey: keptKey) }
    }

    static func shareNote(defaults: UserDefaults = .standard, cloud: NSUbiquitousKeyValueStore = .default) {
        guard defaults.bool(forKey: keptKey), !cloud.bool(forKey: keptKey) else { return }
        cloud.set(true, forKey: keptKey)
        cloud.synchronize()
    }
}
