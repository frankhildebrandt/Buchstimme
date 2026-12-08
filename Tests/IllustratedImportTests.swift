import CoreGraphics
import Foundation
import ImageIO
import XCTest
import ZIPFoundation
@testable import Buchstimme

final class IllustratedImportTests: XCTestCase {
    func testEPUBPlacesFiguresAndHeadingsInTheirTOCChapter() throws {
        let folder = try TextImportFixture.makeWorkspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Illustrationen.epub")
        let archive = try Archive(url: url, accessMode: .create)
        try add("META-INF/container.xml", "<container><rootfiles><rootfile full-path=\"OEBPS/book.opf\"/></rootfiles></container>", to: archive)
        try add("OEBPS/book.opf", """
        <package><manifest><item id="body" href="sections/book.xhtml"/><item id="nav" href="nav.xhtml" properties="nav"/></manifest>
        <spine><itemref idref="body"/></spine></package>
        """, to: archive)
        try add("OEBPS/nav.xhtml", """
        <html><body><nav role="doc-toc"><a href="sections/book.xhtml#one">Eins</a><a href="sections/book.xhtml#two">Zwei</a></nav></body></html>
        """, to: archive)
        try add("OEBPS/sections/book.xhtml", """
        <html><body><h1 id="one">Erster Teil</h1><p>Davor.</p>
        <figure><img src="../images/Karte.jpg" alt="Die Küste"/><figcaption>Die Küste</figcaption></figure><p>Danach.</p>
        <img role="presentation" src="../images/Karte.jpg" alt="Ornament"/><h2 id="two">Zweiter Teil</h2>
        <p>Einleitung.</p><img src="https://example.invalid/entfernt.jpg" alt="Eine ferne Insel"/>
        </body></html>
        """, to: archive)
        try add("OEBPS/images/Karte.jpg", try image(), to: archive)
        let book = try BookImport.read(url) { _ in }
        XCTAssertEqual(book.chapters.map(\.title), ["Eins", "Zwei"])
        let first = book.chapters[0]
        let second = book.chapters[1]
        XCTAssertEqual(first.headings, ["Erster Teil"])
        XCTAssertEqual(second.headings, ["Zweiter Teil"])
        let picture = try XCTUnwrap(first.figures?.first)
        XCTAssertEqual(first.figures?.count, 1)
        try verifyPixels(picture)
        XCTAssertEqual(picture.caption, "Die Küste")
        XCTAssertEqual(first.text.components(separatedBy: "\n\n"), ["Erster Teil", "Davor.", picture.marker, "Danach."])
        let remote = try XCTUnwrap(second.figures?.first)
        XCTAssertNil(remote.jpeg)
        XCTAssertEqual(remote.caption, "Eine ferne Insel")
        XCTAssertEqual(remote.number, 2)
    }

    func testDOCXResolvesEmbeddedDrawingAndUsesItsCaptionOnce() throws {
        let folder = try TextImportFixture.makeWorkspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Illustrationen.docx")
        let archive = try Archive(url: url, accessMode: .create)
        let relationships = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        func drawing(_ id: String, _ decorative: Bool = false) -> String {
            """
            <w:r><w:drawing><wp:inline><wp:docPr id="1" name="Bild" descr="Karte am See">\(decorative ? "<a:extLst><a:ext><adec:decorative val=\"1\"/></a:ext></a:extLst>" : "")</wp:docPr>
            <a:graphic><a:graphicData><a:blip r:embed="\(id)"/></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>
            """
        }
        try add("word/_rels/document.xml.rels", """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="img" Type="\(relationships)/image" Target="media/Karte.jpg"/>
        </Relationships>
        """, to: archive)
        try add("word/document.xml", """
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
         xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"
         xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="\(relationships)"
         xmlns:adec="http://schemas.microsoft.com/office/drawing/2017/decorative"><w:body>
        <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Aufbruch</w:t></w:r></w:p>
        <w:p><w:r><w:t>Davor.</w:t></w:r>\(drawing("img"))</w:p>
        <w:p><w:pPr><w:pStyle w:val="Caption"/></w:pPr><w:r><w:t>Karte am See</w:t></w:r></w:p>
        <w:p>\(drawing("img", true))<w:r><w:t>Danach.</w:t></w:r></w:p>
        <w:p><w:pPr><w:pStyle w:val="Heading2"/></w:pPr><w:r><w:t>Einzelheiten</w:t></w:r></w:p>
        <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Ankunft</w:t></w:r></w:p>
        <w:tbl><w:tr><w:tc><w:p>\(drawing("img"))</w:p></w:tc><w:tc><w:p><w:r><w:t>Rechts.</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
        </w:body></w:document>
        """, to: archive)
        try add("word/media/Karte.jpg", try image(), to: archive)
        let book = try BookImport.read(url) { _ in }
        let chapter = try XCTUnwrap(book.chapters.first)
        let picture = try XCTUnwrap(chapter.figures?.first)
        try verifyPixels(picture)
        XCTAssertEqual(chapter.figures?.count, 1)
        XCTAssertEqual(picture.caption, "Karte am See")
        XCTAssertEqual(chapter.headings, ["Aufbruch", "Einzelheiten"])
        XCTAssertEqual(chapter.text.components(separatedBy: "\n\n"), ["Aufbruch", "Davor.", picture.marker, "Danach.", "Einzelheiten"])
        let second = try XCTUnwrap(book.chapters.last)
        let tableFigure = try XCTUnwrap(second.figures?.first)
        XCTAssertEqual(tableFigure.number, 2)
        XCTAssertEqual(second.text.components(separatedBy: "\n\n"), ["Ankunft", tableFigure.marker, "Rechts."])
    }

    func testEPUBRendersStandaloneAndInlineSVGWithoutLoadingSVGReferences() throws {
        let folder = try TextImportFixture.makeWorkspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Diagramme.epub")
        let archive = try Archive(url: url, accessMode: .create)
        try add("META-INF/container.xml", "<container><rootfiles><rootfile full-path=\"book.opf\"/></rootfiles></container>", to: archive)
        try add("book.opf", "<package><manifest><item id=\"body\" href=\"book.xhtml\"/></manifest><spine><itemref idref=\"body\"/></spine></package>", to: archive)
        let drawing = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 50"><title>Rotes Feld</title>
        <g transform="translate(0, 0)"><path d="M0 0H50V50H0Z" fill="#ff0000"/></g>
        <text x="68" y="12" font-size="6">B</text></svg>
        """
        try add("felder.svg", drawing, to: archive)
        try add("verweis.svg", """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 50">
        <image href="https://example.invalid/foto.png" width="100" height="50"/></svg>
        """, to: archive)
        try add("book.xhtml", """
        <html><body><p>Drei Abbildungen.</p><img src="felder.svg" alt="Datei"/>\(drawing)
        <img src="verweis.svg" alt="Verknüpfte Grafik"/>
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 50"><title>Mit Stilvorlage</title>
        <style>rect { fill: red }</style><rect width="50" height="50"/></svg></body></html>
        """, to: archive)
        let chapter = try XCTUnwrap(BookImport.read(url) { _ in }.chapters.first)
        let figures = try XCTUnwrap(chapter.figures)
        XCTAssertEqual(figures.map(\.caption), ["Datei", "Rotes Feld", "Verknüpfte Grafik", "Mit Stilvorlage"])
        for figure in figures.prefix(2) {
            let data = try XCTUnwrap(figure.jpeg)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, 1_024)
            XCTAssertEqual(image.height, 512)
            let sample = try XCTUnwrap(image.cropping(to: CGRect(x: 256, y: 256, width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            try rgba.withUnsafeMutableBytes { buffer in
                let pixel = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                pixel.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            XCTAssertTrue(rgba[0] > 230 && rgba[1] < 25 && rgba[2] < 25)
        }
        XCTAssertTrue(figures.suffix(2).allSatisfy { $0.jpeg == nil })
    }

    func testMarkdownKeepsRelativeImagesInsideManuscriptFolder() throws {
        let folder = try TextImportFixture.makeWorkspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let manuscript = folder.appendingPathComponent("Buch", isDirectory: true)
        try FileManager.default.createDirectory(at: manuscript, withIntermediateDirectories: true)
        let data = try image()
        let outside = folder.appendingPathComponent("extern.jpg")
        try data.write(to: outside)
        try data.write(to: manuscript.appendingPathComponent("vor Ort.jpg"))
        try FileManager.default.createSymbolicLink(at: manuscript.appendingPathComponent("Link.jpg"), withDestinationURL: outside)
        let url = manuscript.appendingPathComponent("Buch.md")
        try Data("""
        # Anfang

        Vorher ![Der **See**](vor%20Ort.jpg) nachher.

        ## Ende

        ![](vor%20Ort.jpg)

        ![Außen](../extern.jpg) ![Verweis](Link.jpg) ![Netz](https://example.invalid/extern.jpg)
        """.utf8).write(to: url)
        let chapters = try BookImport.read(url) { _ in }.chapters
        XCTAssertEqual(chapters.count, 2)
        let figure = try XCTUnwrap(chapters[0].figures?.first)
        try verifyPixels(figure)
        XCTAssertEqual(figure.caption, "Der See")
        XCTAssertEqual(chapters[0].text.components(separatedBy: "\n\n"), ["Anfang", "Vorher", figure.marker, "nachher."])
        let rest = try XCTUnwrap(chapters[1].figures)
        XCTAssertEqual(rest.map(\.number), [2, 3, 4, 5])
        try verifyPixels(rest[0])
        XCTAssertEqual(rest.map(\.caption), ["", "Außen", "Verweis", "Netz"])
        XCTAssertTrue(rest.dropFirst().allSatisfy { $0.jpeg == nil })
    }

    private func image() throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0, green: 0.4, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 16))
        return try XCTUnwrap(context.makeImage().flatMap(CoverImage.jpeg(from:)))
    }

    private func verifyPixels(_ figure: BookFigure) throws {
        let data = try XCTUnwrap(figure.jpeg)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(decoded.width, 32)
        XCTAssertEqual(decoded.height, 16)
    }

    private func add(_ path: String, _ text: String, to archive: Archive) throws {
        try add(path, Data(text.utf8), to: archive)
    }

    private func add(_ path: String, _ data: Data, to archive: Archive) throws {
        try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) { index, count in
            data.subdata(in: Int(index)..<(Int(index) + count))
        }
    }
}
