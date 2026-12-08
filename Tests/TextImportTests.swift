import Foundation
import XCTest
import ZIPFoundation
@testable import Buchstimme

final class TextImportTests: XCTestCase {
    func testMarkdownImportsHeadingsAndReadableText() throws {
        let directory = try TextImportFixture.makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try TextImportFixture.makeMarkdown(in: directory, extension: "markdown")
        let book = try BookImport.read(source) { _ in }

        XCTAssertEqual(book.format.rawValue, "Markdown")
        XCTAssertEqual(book.metadata.title, TextImportFixture.markdownTitle)
        XCTAssertEqual(book.chapters.map(\.title), TextImportFixture.markdownChapters)
        let first = try XCTUnwrap(book.chapters.first?.text)
        XCTAssertTrue(first.contains("Markdown erzählt eine Geschichte."))
        XCTAssertTrue(first.contains("Lesbarer Linktext"))
        XCTAssertTrue(first.contains("Ein eingestreutes Zitat."))
        XCTAssertTrue(first.contains("Ein Listenpunkt."))
        XCTAssertFalse(first.contains("https://example.org/lesefassung"))
        XCTAssertFalse(first.contains("**erzählt**"))
        XCTAssertTrue(try XCTUnwrap(book.chapters.last?.text).contains("Die Geschichte endet."))
    }

    func testDOCXImportsCoreMetadataAndChapterText() throws {
        let directory = try TextImportFixture.makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try TextImportFixture.makeDOCX(in: directory)
        let book = try BookImport.read(source) { _ in }

        XCTAssertEqual(book.format.rawValue, "DOCX")
        XCTAssertEqual(book.metadata.title, TextImportFixture.docxTitle)
        XCTAssertEqual(book.metadata.author, "Ada Beispiel")
        XCTAssertEqual(book.metadata.languageCode, "de-CH")
        XCTAssertEqual(book.metadata.year, "2026")
        XCTAssertEqual(book.chapters.map(\.title), TextImportFixture.docxChapters)
        let first = try XCTUnwrap(book.chapters.first?.text)
        XCTAssertTrue(first.contains(TextImportFixture.docxBody))
        XCTAssertTrue(first.contains("Unterabschnitt"))
        XCTAssertTrue(first.contains("Weitere Zeile."))
        XCTAssertTrue(try XCTUnwrap(book.chapters.last?.text).contains("Die Reise endet."))
    }
}

enum TextImportFixture {
    static let markdownTitle = "Das Markdown-Buch"
    static let markdownChapters = ["Anfang", "Ende"]
    static let docxTitle = "Das Word-Buch"
    static let docxChapters = ["Aufbruch", "Ankunft"]
    static let docxBody = "Vertraulicher Word-Sprechtext."

    static func makeWorkspace() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func makeMarkdown(in directory: URL, extension suffix: String = "md") throws -> URL {
        let url = directory.appendingPathComponent("Manuskript.\(suffix)")
        try Data("""
        # \(markdownTitle)

        ## Anfang

        Markdown **erzählt** eine Geschichte.

        [Lesbarer Linktext](https://example.org/lesefassung)

        > Ein eingestreutes Zitat.

        - Ein Listenpunkt.

        Ende
        ----

        Die Geschichte endet.
        """.utf8).write(to: url)
        return url
    }

    static func makeDOCX(in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("Manuskript.docx")
        let archive = try Archive(url: url, accessMode: .create)
        func add(_ path: String, _ xml: String) throws {
            let data = Data(xml.utf8)
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) {
                position, length in
                let start = Int(position)
                return data.subdata(in: start..<(start + length))
            }
        }

        try add("[Content_Types].xml", """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
          <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>
        </Types>
        """)
        try add("_rels/.rels", """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
          <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>
        </Relationships>
        """)
        try add("docProps/core.xml", """
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties"
          xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/"
          xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
          <dc:title>\(docxTitle)</dc:title><dc:creator>Ada Beispiel</dc:creator><dc:language>de-CH</dc:language>
          <dcterms:created xsi:type="dcterms:W3CDTF">2026-12-08T08:00:00Z</dcterms:created>
        </cp:coreProperties>
        """)
        try add("word/document.xml", """
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
          <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Aufbruch</w:t></w:r></w:p>
          <w:p><w:r><w:t>\(docxBody)</w:t><w:br/><w:t>Weitere Zeile.</w:t></w:r></w:p>
          <w:p><w:pPr><w:pStyle w:val="Heading2"/></w:pPr><w:r><w:t>Unterabschnitt</w:t></w:r></w:p>
          <w:p><w:r><w:t>Dann geht die Reise weiter.</w:t></w:r></w:p>
          <w:p><w:pPr><w:outlineLvl w:val="0"/></w:pPr><w:r><w:t>Ankunft</w:t></w:r></w:p>
          <w:p><w:r><w:t>Die Reise endet.</w:t></w:r></w:p>
        </w:body></w:document>
        """)
        return url
    }
}
