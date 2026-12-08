import AVFoundation
import CoreText
import Foundation
import XCTest
import ZIPFoundation
@testable import Buchstimme

final class FormatTests: XCTestCase {
    func testAppleBooksPickerListsLocalTitlesByMetadata() throws {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let archive = try makeEPUB(in: workspace)
        let local = workspace.appendingPathComponent("Books", isDirectory: true)
        let cloud = workspace.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        let package = local.appendingPathComponent("12458.epub", isDirectory: true)
        try FileManager.default.unzipItem(at: archive, to: package)
        let protected = local.appendingPathComponent("12459.epub", isDirectory: true)
        try FileManager.default.unzipItem(at: archive, to: protected)
        try Data("<encryption/>".utf8).write(to: protected.appendingPathComponent("META-INF/sinf.xml"))

        let pdf = cloud.appendingPathComponent("7453.pdf")
        var bounds = CGRect(x: 0, y: 0, width: 620, height: 400)
        let context = try XCTUnwrap(CGContext(pdf as CFURL, mediaBox: &bounds,
                                             [kCGPDFContextTitle: "Anleitung", kCGPDFContextAuthor: "Eli Beispiel"] as CFDictionary))
        context.beginPDFPage(nil)
        writeLine("A readable document", into: context)
        context.endPDFPage()
        context.closePDF()
        try FileManager.default.createSymbolicLink(at: cloud.appendingPathComponent("Verweis.epub"), withDestinationURL: archive)

        let result = try AppleBooksLibrary.read([local, cloud, local, workspace.appendingPathComponent("Fehlt")])
        XCTAssertFalse(result.restricted)
        XCTAssertEqual(result.titles.map(\.title), ["Anleitung", "Die Gezeiten"])
        XCTAssertEqual(result.titles.map(\.author), ["Eli Beispiel", "Ada Beispiel"])
        let choice = try XCTUnwrap(result.titles.first { $0.format == .epub })
        let book = try BookImport.read(choice.url) { _ in }
        XCTAssertEqual(book.chapters.map(\.title), ["Ankunft", "Überfahrt", "Ende"])
    }

    func testEPUBSpineAndFragmentChapters() throws {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let source = try makeEPUB(in: workspace)
        let book = try BookImport.read(source) { _ in }

        XCTAssertEqual(book.metadata.title, "Die Gezeiten")
        XCTAssertEqual(book.metadata.author, "Ada Beispiel")
        XCTAssertEqual(book.metadata.series, "Die Küste")
        XCTAssertEqual(book.metadata.volume, "2")
        XCTAssertEqual(book.chapters.map(\.title), ["Ankunft", "Überfahrt", "Ende"])
        let arrival = try XCTUnwrap(book.chapters.first { $0.title == "Ankunft" }).text
        XCTAssertTrue(arrival.contains("Das erste Boot legte an."))
        XCTAssertTrue(arrival.contains("Heute ist Montag. Das Segelboot legt ab."))
        XCTAssertTrue(arrival.contains("Wind & Wetter an Deck."))
        XCTAssertFalse(arrival.contains("Zweiter Abschnitt"))
        XCTAssertFalse(arrival.contains("[1]"))
        XCTAssertTrue(try XCTUnwrap(book.chapters.first { $0.title == "Überfahrt" }).text.contains("Das Schiff fuhr bei Nacht."))
        XCTAssertEqual(Draft(book: book).voice.language, .de)

        let package = workspace.appendingPathComponent("Bücher-Kopie.epub", isDirectory: true)
        try FileManager.default.unzipItem(at: source, to: package)
        let folderBook = try BookImport.read(package) { _ in }
        XCTAssertEqual(folderBook.chapters.map(\.text), book.chapters.map(\.text))
    }

    func testPDFExtractsTextAndRecognizesScannedPage() throws {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let url = workspace.appendingPathComponent("Dokument.pdf")
        let title = "A quiet morning in the city"
        var page = CGRect(x: 0, y: 0, width: 620, height: 400)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &page, [kCGPDFContextTitle: "A short book"] as CFDictionary))
        context.beginPDFPage(nil)
        let nativeText = "The first chapter begins — déjà vu!"
        writeLine(nativeText, into: context)
        context.endPDFPage()

        let raster = try XCTUnwrap(CGContext(data: nil, width: 620, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        raster.setFillColor(gray: 1, alpha: 1)
        raster.fill(page)
        writeLine(title, into: raster)
        let scanned = try XCTUnwrap(raster.makeImage())
        context.beginPDFPage(nil)
        context.draw(scanned, in: page)
        context.endPDFPage()
        let header = "Seite 3 — geprüft"
        let footer = "© Archiv"
        context.beginPDFPage(nil)
        context.draw(scanned, in: page)
        writeLine(header, into: context, y: 340)
        writeLine(footer, into: context, y: 40)
        context.endPDFPage()
        let bookmarks = [
            [kCGPDFOutlineTitle as String: "Beginn", kCGPDFOutlineDestination as String: 1],
            [kCGPDFOutlineTitle as String: "Scan", kCGPDFOutlineDestination as String: 2],
            [kCGPDFOutlineTitle as String: "Mischseite", kCGPDFOutlineDestination as String: 3]
        ]
        CGPDFContextSetOutline(context, [kCGPDFOutlineChildren as String: bookmarks] as CFDictionary)
        context.closePDF()

        let book = try BookImport.read(url) { _ in }
        XCTAssertEqual(book.metadata.title, "A short book")
        XCTAssertEqual(book.chapters.map(\.title), ["Beginn", "Scan", "Mischseite"])
        XCTAssertEqual(try XCTUnwrap(book.chapters.first { $0.title == "Beginn" }).text, nativeText)
        XCTAssertTrue(try XCTUnwrap(book.chapters.first { $0.title == "Scan" }).text.contains(title))
        let hybrid = try XCTUnwrap(book.chapters.first { $0.title == "Mischseite" }).text
        XCTAssertEqual(hybrid.split(whereSeparator: \.isWhitespace).joined(separator: " "), [header, title, footer].joined(separator: " "))
        XCTAssertNotNil(book.cover)
        XCTAssertTrue(book.importNotes.contains("Texterkennung auf 2 Seiten."))
    }

    func testM4BReadsInAppleMediaFramework() async throws {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let audio = workspace.appendingPathComponent("Sprache.wav")
        // Deliberately avoid AAC packet boundaries to detect sample-position rounding.
        let frames = 23_713
        let samples: [Float] = (0..<frames).map { 0.2 * sin(Float($0) * .pi / 25) }
        try PCM.save(samples, to: audio)
        let actualFrames = try AVAudioFile(forReading: audio).length
        let chapters = [
            RenderedChapter(title: "Ankunft", segments: [audio, audio]),
            RenderedChapter(title: "Überfahrt – 田", segments: [audio])
        ]
        let cover = try XCTUnwrap(makeCover())
        let metadata = BookMetadata(title: "Die Gezeiten", author: "Ada Beispiel", narrator: "Erzählstimme",
                                    series: "Die Küste", volume: "2", summary: "Eine Reise.")
        var draft = Draft(book: Book(metadata: metadata, chapters: [], cover: cover, sourceName: "Test.epub", format: .epub))
        draft.voice.language = .de
        let url = workspace.appendingPathComponent("Die Gezeiten.m4b")
        try AudiobookExport.write(chapters, for: draft, to: url)

        let asset = AVURLAsset(url: url)
        let playable = try await asset.load(.isPlayable)
        let duration = try await asset.load(.duration).seconds
        let expectedSecond = Double(actualFrames * 2) / 24_000 + draft.output.segmentPause + draft.output.chapterPause
        XCTAssertTrue(playable)
        XCTAssertEqual(duration, expectedSecond + Double(actualFrames) / 24_000, accuracy: 0.002)

        let chaptersRead = try await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: ["de"])
        XCTAssertEqual(chaptersRead.count, chapters.count)
        var titles: [String] = []
        for chapter in chaptersRead {
            let item = try XCTUnwrap(chapter.items.first)
            titles.append(try await item.load(.stringValue) ?? "")
        }
        XCTAssertEqual(titles, chapters.map(\.title))
        XCTAssertEqual(try XCTUnwrap(chaptersRead.last).timeRange.start.seconds, expectedSecond, accuracy: 0.002)

        let tags = try await asset.load(.metadata)
        let title = try XCTUnwrap(AVMetadataItem.metadataItems(from: tags, filteredByIdentifier: .iTunesMetadataSongName).first)
        let storedTitle = try await title.load(.stringValue)
        XCTAssertEqual(storedTitle, "Die Gezeiten")
        let artwork = try XCTUnwrap(AVMetadataItem.metadataItems(from: tags, filteredByIdentifier: .iTunesMetadataCoverArt).first)
        let storedCover = try await artwork.load(.dataValue)
        XCTAssertEqual(storedCover, cover)
    }

    private func makeEPUB(in workspace: URL) throws -> URL {
        let url = workspace.appendingPathComponent("Gezeiten.epub")
        let archive = try Archive(url: url, accessMode: .create)
        func add(_ path: String, _ text: String) throws {
            let bytes = Data(text.utf8)
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(bytes.count), compressionMethod: .deflate) {
                position, length in
                return bytes.subdata(in: Int(position)..<(Int(position) + length))
            }
        }
        try add("META-INF/container.xml", """
        <container xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles><rootfile full-path="Book/package.opf"/></rootfiles>
        </container>
        """)
        try add("Book/package.opf", """
        <package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/">
          <metadata>
            <dc:title>Die Gezeiten</dc:title><dc:creator>Ada Beispiel</dc:creator><dc:language>de-CH</dc:language>
            <meta id="series" property="belongs-to-collection">Die Küste</meta><meta refines="#series" property="group-position">2</meta>
          </metadata>
          <manifest>
            <item id="nav" href="navigation.xhtml" properties="nav"/>
            <item id="end" href="Ende.xhtml"/>
            <item id="start" href="Teil%201.xhtml"/>
          </manifest>
          <spine><itemref idref="nav"/><itemref idref="start"/><itemref idref="end"/></spine>
        </package>
        """)
        try add("Book/navigation.xhtml", """
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
          <body><nav epub:type="toc"><ol>
           <li><a href="Teil%201.xhtml#eins">Ankunft</a></li>
           <li><a href="Teil%201.xhtml#zwei">Überfahrt</a></li>
           <li><a href="Ende.xhtml">Ende</a></li>
          </ol></nav></body>
        </html>
        """)
        try add("Book/Teil 1.xhtml", """
        <!DOCTYPE html [<!ENTITY nbsp "&#160;">]>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
          <body>
            <h1 id="eins">Erster Abschnitt</h1><p>Das erste Boot legte an.<a epub:type="noteref">[1]</a></p>
            <p><span>Heute</span> <em>ist</em> <b>Montag</b>. Das <span>Segel</span><span>boot</span> legt ab.</p>
            <p>Wind &amp; Wetter an&nbsp;Deck.</p>
            <h1 id="zwei">Zweiter Abschnitt</h1><p>Das Schiff fuhr bei Nacht.</p>
          </body>
        </html>
        """)
        try add("Book/Ende.xhtml", "<html><body><p>Am nächsten Tag erreichten sie den Hafen.</p></body></html>")
        return url
    }

    private func writeLine(_ text: String, into context: CGContext, y: CGFloat = 270) {
        let font = CTFontCreateWithName("Helvetica" as CFString, 32, nil)
        let line = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        context.setFillColor(gray: 0, alpha: 1)
        context.textPosition = CGPoint(x: 42, y: y)
        CTLineDraw(CTLineCreateWithAttributedString(line), context)
    }

    private func makeCover() -> Data? {
        let context = CGContext(data: nil, width: 80, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.setFillColor(red: 0.6, green: 0.5, blue: 0.9, alpha: 1)
        context?.fill(CGRect(x: 0, y: 0, width: 80, height: 100))
        return context?.makeImage().flatMap(CoverImage.jpeg(from:))
    }
}

final class MLXTests: XCTestCase {
    func testRequestedVoiceProfilesEndToEnd() async throws {
        let requested = ProcessInfo.processInfo.environment["BUCHSTIMME_TEST_MODELS"] ?? ""
        let kinds = requested.split(separator: ",").compactMap { VoiceModel(rawValue: String($0)) }
        try XCTSkipIf(kinds.isEmpty, "Set BUCHSTIMME_TEST_MODELS to run real local synthesis.")
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let chapters = [
            Chapter(title: "Aufbruch", text: "An diesem Morgen stand die Sonne schon hoch am Himmel."),
            Chapter(title: "Ankunft", text: "Vor ihnen lag ein kleiner Hafen, still und friedlich.")
        ]
        var draft = Draft(book: Book(metadata: BookMetadata(title: "Aufbruch"), chapters: chapters,
                                    sourceName: "Hörprobe.epub", format: .epub))
        draft.voice.language = .de
        let engine = VoiceEngine()
        var reference: URL?
        for kind in kinds {
            draft.voice.model = kind
            if kind == .clone {
                let source = try XCTUnwrap(reference, "Run a voice profile before the reference voice.")
                let name = "Stimmprobe.wav"
                try FileManager.default.copyItem(at: source, to: workspace.appendingPathComponent(name))
                draft.voice.reference = ReferenceAudio(file: name, name: name)
                draft.voice.referenceText = chapters[0].text
            }
            let clips = try await engine.preview(draft, chapter: chapters[0], workspace: workspace) { _ in }
            let preview = try XCTUnwrap(clips.first)
            XCTAssertTrue(PCM.isReadable(at: preview), kind.rawValue)
            if kind != .clone { reference = preview }

            let target = workspace.appendingPathComponent(kind.rawValue + ".m4b")
            try await engine.render(draft, workspace: workspace, to: target) { _ in }
            let asset = AVURLAsset(url: target)
            let exported = try await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: ["de"])
            XCTAssertEqual(exported.count, chapters.count, kind.rawValue)
        }
    }
}

private func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}
