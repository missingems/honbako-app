import CoreData
import Foundation
import HonbakoKit

struct SavedSource: Hashable, Sendable {
    enum Kind: UInt8, Sendable { case komga = 1, files, kavita, suwayomi }

    let kind: Kind, key: String
    var name: String, address: String

    static var files: SavedSource {
        .init(kind: .files, key: FilesSource.key, name: NSLocalizedString("general.myFiles"), address: "")
    }

    func open() -> HonbakoKit.Source {
        switch kind {
        case .files: FilesSource.open()
        case .komga: .komga(key: key, name: name, server: address)
        case .kavita: .kavita(key: key, name: name, server: address)
        case .suwayomi: .suwayomi(key: key, name: name, server: address)
        }
    }
}

extension SavedSource {
    init?(_ bytes: Data) {
        var rest = bytes[...]
        guard let kind = rest.popFirst().flatMap(Kind.init) else { return nil }
        guard kind != .files else { self = .files; return }
        var texts: [String] = []
        for _ in 0..<3 {
            var length = 0, shift = 0, isLast = false
            while !isLast {
                guard shift < 35, let byte = rest.popFirst() else { return nil }
                length |= Int(byte & 127) << shift
                (shift, isLast) = (shift + 7, byte < 128)
            }
            guard length <= rest.count else { return nil }
            texts.append(String(validating: rest.prefix(length), as: UTF8.self) ?? "")
            rest = rest.dropFirst(length)
        }
        self.init(kind: kind, key: texts[0], name: texts[1], address: texts[2])
    }

    var bytes: Data {
        var bytes = Data([kind.rawValue])
        guard kind != .files else { return bytes }
        for text in [key, name, address] {
            var length = text.utf8.count
            while length > 127 {
                bytes.append(UInt8(length & 127) | 128)
                length >>= 7
            }
            bytes.append(UInt8(length))
            bytes.append(contentsOf: text.utf8)
        }
        return bytes
    }
}

extension SavedSource {
    init?(_ row: SourceRow) {
        guard let bytes = row.customSource as? Data else { return nil }
        self.init(bytes)
    }

    static func row(_ key: String, in context: NSManagedObjectContext) -> SourceRow? {
        context.all(SourceRow.self, NSPredicate(format: "id == %@", key)).first
    }

    func keep(in context: NSManagedObjectContext) {
        let row = Self.row(key, in: context) ?? context.new(SourceRow.self)
        row.id = key
        row.apiVersion = "0.7"
        row.customSource = bytes as NSData
    }

    static func all(in context: NSManagedObjectContext) -> [SavedSource] {
        var found: [SavedSource] = []
        for row in context.all(SourceRow.self) {
            guard let saved = SavedSource(row) else { continue }
            if found.contains(where: { $0.key == saved.key }) { context.delete(row) } else { found.append(saved) }
        }
        return found
    }

    static func all() async -> [SavedSource] {
        await LibraryDatabase.ready().container.offMain { context in
            let found = all(in: context)
            if context.hasChanges { _ = context.keep("one row for each source") }
            return found
        }
    }

    static func keys() async -> Set<String> {
        await LibraryDatabase.shared.container.offMain { context in
            Set(context.all(SourceRow.self).compactMap(\.id))
        }
    }

    static func find(_ key: String) async -> SavedSource? {
        await LibraryDatabase.shared.container.offMain { row(key, in: $0).flatMap(SavedSource.init) }
    }
}
