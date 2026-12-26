import Foundation

extension String {
    var normalized: String { precomposedStringWithCanonicalMapping }
}
