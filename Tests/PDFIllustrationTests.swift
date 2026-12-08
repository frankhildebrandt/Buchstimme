import CoreText
import Foundation
import ImageIO
import XCTest
@testable import Buchstimme

final class PDFIllustrationTests: XCTestCase {
    func testImagesAndCaptionedChartsStayInTheirBookmarkedChapters() throws {
        let directory = try TextImportFixture.makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Abbildungen.pdf")
        var page = CGRect(x: 0, y: 0, width: 600, height: 760)
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &page, nil))
        let rgb = CGColorSpaceCreateDeviceRGB()
        let image = try XCTUnwrap(CGContext(data: nil, width: 180, height: 100, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        image.setFillColor(red: 0.9, green: 0.1, blue: 0.2, alpha: 1)
        image.fill(CGRect(x: 0, y: 0, width: 180, height: 100))
        let photo = try XCTUnwrap(image.makeImage())
        let header = "Statistischer Jahresbericht"
        let intro = "Zuerst lesen wir den Abschnitt über die Erhebung und ihre Auswertung."
        let after = "Hier folgt ein weiteres Beispiel für den laufenden Text."
        func begin() {
            pdf.beginPDFPage(nil)
            write(header, y: 720, into: pdf)
            write(intro, y: 610, into: pdf)
        }
        begin()
        let photoCaption = "Abb. 1: Das Gelände"
        pdf.draw(photo, in: CGRect(x: 80, y: 395, width: 280, height: 160))
        write(photoCaption, y: 375, into: pdf)
        write(after, y: 256, into: pdf)
        pdf.endPDFPage()

        begin()
        pdf.setFillColor(red: 0.1, green: 0.6, blue: 0.8, alpha: 1)
        for (i, height) in [70, 115, 140, 95].enumerated() {
            pdf.fill(CGRect(x: 80 + i * 45, y: 380, width: 35, height: height))
        }
        let chartCaption = "Abbildung 2. Jahresumsatz"
        write(chartCaption, y: 360, into: pdf)
        write(after, y: 240, into: pdf)
        pdf.endPDFPage()

        begin()
        write("Abbildung 9 zeigt ähnliche Werte.", y: 480, into: pdf)
        write(after, y: 240, into: pdf)
        pdf.endPDFPage()
        begin()
        for (i, height) in [60, 95, 130].enumerated() {
            pdf.fill(CGRect(x: 80 + i * 48, y: 390, width: 35, height: height))
        }
        write(after, y: 240, into: pdf)
        pdf.endPDFPage()
        let labels = ["Aufnahme", "Diagramm", "Text", "Ohne Bildunterschrift"]
        let bookmarks = labels.enumerated().map { [kCGPDFOutlineTitle as String: $0.element,
                                                  kCGPDFOutlineDestination as String: $0.offset + 1] as [String: Any] }
        CGPDFContextSetOutline(pdf, [kCGPDFOutlineChildren as String: bookmarks] as CFDictionary)
        pdf.closePDF()

        let book = try PDFImport.read(url) { _ in }
        XCTAssertEqual(book.chapters.map(\.title), labels)
        XCTAssertEqual(book.chapters.count, 4)
        for (chapter, expected) in zip(book.chapters, [photoCaption, chartCaption]) {
            let figures = try XCTUnwrap(chapter.figures)
            XCTAssertEqual(figures.count, 1)
            let figure = try XCTUnwrap(figures.first)
            XCTAssertEqual(figure.caption, expected)
            XCTAssertFalse(chapter.text.contains(expected))
            XCTAssertEqual(chapter.originalSpeechText(chapter.text).components(separatedBy: expected).count, 2)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(try XCTUnwrap(figure.jpeg) as CFData, nil))
            let bitmap = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertGreaterThan(bitmap.width, bitmap.height)
            XCTAssertLessThanOrEqual(max(bitmap.width, bitmap.height), 1_000)
            let paragraphs = chapter.text.components(separatedBy: "\n\n")
            let marker = try XCTUnwrap(paragraphs.firstIndex(of: figure.marker))
            XCTAssertTrue(paragraphs[..<marker].joined().contains(intro))
            XCTAssertTrue(paragraphs.dropFirst(marker + 1).joined().contains(after))
        }
        XCTAssertNil(book.chapters.first { $0.title == "Text" }?.figures)
        let final = try XCTUnwrap(book.chapters.last)
        let uncaptioned = try XCTUnwrap(final.figures?.first)
        XCTAssertEqual(uncaptioned.caption, "")
        XCTAssertNotNil(uncaptioned.jpeg)
        XCTAssertEqual(final.text.components(separatedBy: "\n\n"), [header, intro, uncaptioned.marker, after])
        XCTAssertFalse(final.originalSpeechText(final.text).contains(uncaptioned.marker))
        for chapter in book.chapters {
            XCTAssertEqual(chapter.headings, [header])
            XCTAssertTrue(chapter.text.components(separatedBy: "\n\n").contains(header))
        }
        let limited = try PDFImport.read(url, figureByteLimit: 1) { _ in }
        let placeholders = limited.chapters.flatMap { $0.figures ?? [] }
        XCTAssertEqual(placeholders.map(\.caption), [photoCaption, chartCaption, ""])
        XCTAssertTrue(placeholders.allSatisfy { $0.jpeg == nil })
        XCTAssertTrue(limited.importNotes.contains { $0.contains("3 Abbildungen") && $0.contains("Speichergrenze") })
        XCTAssertFalse(book.importNotes.contains { $0.contains("Speichergrenze") })
    }

    func testRepeatedNativeAndOCRHeadersAreKeptOnceInReadingOrder() throws {
        let directory = try TextImportFixture.makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Kopfzeilen.pdf")
        var page = CGRect(x: 0, y: 0, width: 600, height: 700)
        let header = "The Coastal Review"
        let body = "The lighthouse stands on the coast."
        let raster = try XCTUnwrap(CGContext(data: nil, width: 600, height: 700, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        raster.setFillColor(gray: 1, alpha: 1)
        raster.fill(page)
        write(header, y: 665, into: raster)
        write(body, y: 400, into: raster)
        let image = try XCTUnwrap(raster.makeImage())
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &page, nil))
        for number in 1...3 {
            pdf.beginPDFPage(nil)
            if number == 2 {
                write(header, y: 665, into: pdf)
                write(body, y: 400, into: pdf)
            } else {
                pdf.draw(image, in: page)
            }
            pdf.endPDFPage()
        }
        pdf.closePDF()

        let book = try PDFImport.read(url) { _ in }
        let chapter = try XCTUnwrap(book.chapters.first)
        XCTAssertEqual(chapter.headings, [header])
        XCTAssertEqual(chapter.text.components(separatedBy: "\n\n"), [header, body, header, body, header, body])
        XCTAssertTrue(book.importNotes.contains("Texterkennung auf 2 Seiten."))
    }

    func testFullPageScanKeepsOCRWithoutAFigureAttachment() throws {
        let directory = try TextImportFixture.makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Scan.pdf")
        var page = CGRect(x: 0, y: 0, width: 600, height: 700)
        let raster = try XCTUnwrap(CGContext(data: nil, width: 600, height: 700, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        raster.setFillColor(gray: 1, alpha: 1)
        raster.fill(page)
        write("Figure 1: A line on the scanned page.", y: 420, into: raster)
        write("This paragraph was captured from an older printed document.", y: 370, into: raster)
        write("The page contains lines of text that should be read aloud.", y: 320, into: raster)
        let image = try XCTUnwrap(raster.makeImage())
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &page, nil))
        pdf.beginPDFPage(nil)
        pdf.draw(image, in: page)
        pdf.endPDFPage()
        pdf.beginPDFPage(nil)
        pdf.draw(image, in: page.insetBy(dx: 70, dy: 100))
        pdf.endPDFPage()
        pdf.closePDF()

        let chapter = try XCTUnwrap(PDFImport.read(url) { _ in }.chapters.first)
        XCTAssertTrue(chapter.text.contains("the scanned page"))
        XCTAssertNil(chapter.figures)
    }

    private func write(_ text: String, y: CGFloat, into context: CGContext) {
        let font = CTFontCreateWithName("Helvetica" as CFString, 13, nil)
        let line = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        context.setFillColor(gray: 0, alpha: 1)
        context.textPosition = CGPoint(x: 70, y: y)
        CTLineDraw(CTLineCreateWithAttributedString(line), context)
    }
}
