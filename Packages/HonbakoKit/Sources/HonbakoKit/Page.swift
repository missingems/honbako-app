import Foundation
#if canImport(UIKit)
import UIKit
public typealias Picture = UIImage
#else
import AppKit
public typealias Picture = NSImage
#endif

public typealias PageContext = [String: String]

public struct Page: Hashable, Sendable {
    public enum Leaf: Hashable, @unchecked Sendable {
        case at(URL, PageContext? = nil)
        case packed(String, in: URL)
        case drawn(Picture)
        case written(String)
    }

    public var leaf: Leaf
    public var note: String?

    public init(_ leaf: Leaf, note: String? = nil) {
        (self.leaf, self.note) = (leaf, note)
    }
}
