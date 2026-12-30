import UIKit

@MainActor
final class HonbakoWidgetBindings {
    typealias Binding = HonbakoWidgetSnapshot.Binding

    private struct Look {
        let binding: Binding, pages: Int, tint: HonbakoCoverTint?
    }

    private static let scale: CGFloat = 2
    private var tints: [String: HonbakoCoverTint?] = [:]

    func bindings(of books: [HonbakoBook], images: [String: UIImage], in directory: URL, mayDraw: Bool) async -> [String: Binding] {
        var looks = [Look(binding: .ordinary, pages: 160, tint: nil)], bound: [String: Binding] = [:]
        for book in books {
            let isHardback = HonbakoBoundBook.binding(of: book) == .hardback, pages = HonbakoBoundBook.pages(of: book) / 40 * 40
            let onRight = HonbakoBoundBook.spineOnRight(book)
            let tint = isHardback ? await tint(of: book, images: images, in: directory) : nil
            var body = "\(isHardback ? "hardback" : "paperback")-\(pages)-\(onRight ? "right" : "left")"
            if isHardback {
                let cloth = HonbakoBoundBook.Colours(for: tint).cloth
                body += "-" + (0..<3).map { String(format: "%02x", Int((cloth[$0] * 255).rounded())) }.joined()
            }
            let binding = Binding(isHardback: isHardback, spineOnRight: onRight, body: body)
            if !looks.contains(where: { $0.binding == binding }) { looks.append(Look(binding: binding, pages: pages, tint: tint)) }
            bound[HonbakoWidgetFiles.Cover.id(of: book)] = binding
        }
        if mayDraw {
            for look in looks {
                for dark in [false, true] { await draw(look, dark: dark, in: directory) }
            }
        }
        return bound
    }

    private func draw(_ look: Look, dark: Bool, in directory: URL) async {
        guard let body = look.binding.body,
              let url = HonbakoWidgetSnapshot.bodyURL(file: Binding.file(body, dark: dark), directory: directory),
              !FileManager.default.fileExists(atPath: url.path) else { return }
        let shape = HonbakoShelfBook.Shape(size: look.binding.print.size, binding: look.binding.isHardback ? .hardback : .paperback,
                                           pages: look.pages, onRight: look.binding.spineOnRight, dark: dark, scale: Self.scale)
        guard let picture = await HonbakoShelfPress.shared.make(.init(shape, tint: look.tint)) else { return }
        await Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? picture.pngData()?.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }.value
    }

    private func tint(of book: HonbakoBook, images: [String: UIImage], in directory: URL) async -> HonbakoCoverTint? {
        for name in HonbakoWidgetFiles.Cover(book)?.names ?? [] {
            if let known = tints[name] { return known }
            let image = images[name], url = HonbakoWidgetSnapshot.coverURL(file: name, directory: directory)
            let read = await Task.detached(priority: .utility) { () -> HonbakoCoverTint?? in
                guard let data = url.flatMap({ try? Data(contentsOf: $0) }) ?? image.flatMap(HonbakoWidgetFiles.jpeg),
                      let cover = UIImage(data: data)?.cgImage else { return nil }
                return .some(HonbakoCoverTint.dominant(in: cover))
            }.value
            guard let read else { continue }
            tints[name] = .some(read)
            return read
        }
        return nil
    }
}
