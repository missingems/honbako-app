import CoreData
import Foundation

enum CopiedValue {
    static func date(_ value: Any?) -> Date? {
        value as? Date ?? (value as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
    }

    static func bytes(_ value: Any?) -> Data? {
        value as? Data ?? (value as? String).flatMap { Data(base64Encoded: $0) }
    }

    static func fitted(_ value: Any?, to column: NSAttributeDescription) -> NSObject? {
        guard let value, !(value is NSNull) else { return nil }
        let number = value as? NSNumber
        return switch column.type {
        case .string: value as? NSString
        case .date: date(value) as NSDate?
        case .boolean: number.map { NSNumber(value: $0.boolValue) }
        case .integer16: number.map { NSNumber(value: Int16(clamping: $0.int64Value)) }
        case .integer32: number.map { NSNumber(value: Int32(clamping: $0.int64Value)) }
        case .integer64: number.map { NSNumber(value: $0.int64Value) }
        case .float: number.map { NSNumber(value: $0.floatValue) }
        case .double: number
        case .transformable: (value as? [String]).map { $0 as NSArray } ?? bytes(value).map { $0 as NSData }
        default: nil
        }
    }
}
