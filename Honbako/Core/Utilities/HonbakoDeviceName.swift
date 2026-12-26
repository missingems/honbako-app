import UIKit

extension String {
    @MainActor var namingThisDevice: String { naming(isPad: UIDevice.current.userInterfaceIdiom == .pad) }

    func naming(isPad: Bool) -> String {
        guard isPad, !contains("iPad"), !contains("iPhone Duo") else { return self }
        return replacingOccurrences(of: "iPhone", with: "iPad")
    }
}
