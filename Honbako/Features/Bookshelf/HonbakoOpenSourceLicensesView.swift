import SwiftUI

struct HonbakoOpenSourceLicensesView: View {
    static func text(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "Licenses")
    }

    private static var runtimeLicenses: URL? {
        Bundle.main.url(forResource: "JavaRuntimeLicenses", withExtension: nil)
    }

    private static var moduleNotices: URL? {
        Bundle.main.resourceURL?.appending(path: "jre/legal", directoryHint: .isDirectory)
    }

    var body: some View {
        List {
            Group {
                Section("Honbako") {
                    file("GNU General Public License", Self.text("LICENSE"))
                    file("Additional Permission", Self.text("ADDITIONAL-PERMISSION.md"))
                    Link(destination: HonbakoLinks.sourceCode) { Text("Source Code and Credits") }
                }
                Section("App Libraries") {
                    file("Swift Packages", Self.text("THIRD-PARTY-LICENSES.txt"))
                }
                if let folder = Self.runtimeLicenses {
                    Section {
                        row("Extension Libraries", folder.appending(path: "extension-libraries"))
                        row("Eclipse OpenJ9", folder.appending(path: "openj9"))
                        row("Eclipse OMR", folder.appending(path: "omr"))
                        row("OpenJDK Class Library", folder.appending(path: "openjdk"))
                        if let modules = Self.moduleNotices, FileManager.default.fileExists(atPath: modules.path) {
                            row("Java Modules", modules)
                        }
                        row("libffi", folder.appending(path: "libffi"))
                        row("zlib", folder.appending(path: "zlib"))
                        row("Our Changes", folder.appending(path: "patches"))
                        NavigationLink("Source Versions") {
                            HonbakoLicenseTextView(file: folder.appending(path: "SOURCES.txt"))
                        }
                    } header: {
                        Text("Extension Runtime")
                    } footer: {
                        Text("Honbako runs extensions with Eclipse OpenJ9 and the OpenJDK class library, with the changes listed in Our Changes. The class library is licensed under the GNU General Public License version 2 with the Classpath Exception. For at least three years after you receive this version of Honbako, you can get the complete source code of these components and our changes by emailing jun@honbako.xyz, for no more than the cost of sending it. Source Versions names the exact versions used.")
                    }
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .navigationTitle("Open-Source Licenses")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func file(_ title: LocalizedStringKey, _ file: URL?) -> some View {
        if let file { NavigationLink(title) { HonbakoLicenseTextView(file: file) } }
    }

    @ViewBuilder
    private func row(_ title: LocalizedStringKey, _ folder: URL) -> some View {
        if FileManager.default.fileExists(atPath: folder.path) {
            NavigationLink(title) { HonbakoLicenseFolderView(folder: folder) }
        }
    }
}

private struct HonbakoLicenseFolderView: View {
    let folder: URL

    private var items: [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        return contents.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    var body: some View {
        List {
            Group {
                ForEach(items, id: \.self) { item in
                    if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                        NavigationLink { HonbakoLicenseFolderView(folder: item) } label: {
                            Label(item.lastPathComponent, systemImage: "folder")
                        }
                    } else {
                        NavigationLink { HonbakoLicenseTextView(file: item) } label: {
                            Label(item.lastPathComponent, systemImage: "doc.text")
                        }
                    }
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .navigationTitle(folder.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct HonbakoLicenseTextView: View {
    let file: URL
    @State private var text: String?

    var body: some View {
        ScrollView {
            Text(verbatim: text ?? "")
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .honbakoPaperListBackground()
        .navigationTitle(file.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .task { text = await Self.read(file) }
    }

    @MainActor
    private static func read(_ file: URL) async -> String {
        guard let data = try? Data(contentsOf: file) else { return "" }
        if file.pathExtension.lowercased() == "html",
           let html = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html,
                                                                     .characterEncoding: String.Encoding.utf8.rawValue],
                                              documentAttributes: nil) {
            return html.string
        }
        return String(decoding: data, as: UTF8.self)
    }
}
