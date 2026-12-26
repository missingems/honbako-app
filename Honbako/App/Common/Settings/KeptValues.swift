import Foundation

struct KeptValues: @unchecked Sendable {
    var defaults = UserDefaults.standard

    subscript(name: String) -> Any? {
        get {
            HonbakoSecrets.isSecret(name) ? HonbakoSecrets.string(forKey: name, defaults: defaults) : defaults.object(forKey: name)
        }
        nonmutating set {
            if !HonbakoSecrets.isSecret(name) {
                defaults.set(newValue, forKey: name)
            } else if let text = newValue as? String {
                HonbakoSecrets.set(text, forKey: name, defaults: defaults)
            } else {
                HonbakoSecrets.remove(forKey: name, defaults: defaults)
            }
        }
    }
}
