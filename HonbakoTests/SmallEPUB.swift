import Foundation
import ZIPFoundation

enum SmallEPUB {
    static func data(saying words: String) throws -> Data {
        let archive = try Archive(accessMode: .create)
        let files = [
            "mimetype": "application/epub+zip",
            "META-INF/container.xml": """
            <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>\
            <rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
            """,
            "book.opf": """
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">\
            <dc:title>Small</dc:title></metadata><manifest><item id="one" href="one.xhtml" media-type="application/xhtml+xml"/>\
            </manifest><spine><itemref idref="one"/></spine></package>
            """,
            "one.xhtml": "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>\(words)</p></body></html>"
        ]
        for (path, text) in files.sorted(by: { $0.key < $1.key }) {
            let bytes = Data(text.utf8)
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(bytes.count)) { position, size in
                bytes.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return archive.data ?? Data()
    }
}
