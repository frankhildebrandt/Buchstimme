import CoreGraphics
import CoreText
import Darwin
import Foundation
import XCTest
@testable import Buchstimme

final class MCPTests: XCTestCase {
    func testCurrentProtocolDiscoversToolsWithoutInitialization() throws {
        let server = try MCPTestProcess()

        // A modern client can invoke a method before discovering the server.
        let list = try complete(server.call("tools/list"))
        let tools = try XCTUnwrap(list["tools"] as? [JSONObject])
        XCTAssertEqual(Set(tools.compactMap { $0["name"] as? String }), Set([
            "inspect_book", "start_audiobook_export", "get_audiobook_export", "cancel_audiobook_export"
        ]))
        XCTAssertTrue(tools.allSatisfy { ($0["inputSchema"] as? JSONObject)?["type"] as? String == "object" })
        XCTAssertNotNil(list["ttlMs"] as? Int)
        XCTAssertEqual(list["cacheScope"] as? String, "public")

        let discovery = try complete(server.call("server/discover"))
        XCTAssertTrue(try XCTUnwrap(discovery["supportedVersions"] as? [String]).contains(MCPTestProcess.currentVersion))
        XCTAssertNotNil((discovery["capabilities"] as? JSONObject)?["tools"] as? JSONObject)

        let unsupported = try rpcError(server.call("tools/list", version: "1900-01-01"))
        XCTAssertEqual(unsupported["code"] as? Int, -32022)
        let versions = try XCTUnwrap(unsupported["data"] as? JSONObject)
        XCTAssertEqual(versions["requested"] as? String, "1900-01-01")
        XCTAssertTrue(try XCTUnwrap(versions["supported"] as? [String]).contains(MCPTestProcess.currentVersion))

        XCTAssertEqual(try rpcError(server.call("ping"))["code"] as? Int, -32601)
        XCTAssertEqual(try rpcError(server.tool("unknown_tool"))["code"] as? Int, -32602)
        XCTAssertEqual(try rpcError(server.call("tools/call", params: ["arguments": [:]]))["code"] as? Int, -32602)
        try server.finish()
    }

    func testLegacyClientInitializesAndListsTools() throws {
        let server = try MCPTestProcess()
        let initialization = try XCTUnwrap(server.call("initialize", params: [
            "protocolVersion": "2025-11-25",
            "capabilities": [:],
            "clientInfo": ["name": "BuchstimmeTests", "version": "1"]
        ], version: nil)["result"] as? JSONObject)
        XCTAssertEqual(initialization["protocolVersion"] as? String, "2025-11-25")
        XCTAssertNotNil(initialization["serverInfo"] as? JSONObject)
        XCTAssertNotNil((initialization["capabilities"] as? JSONObject)?["tools"] as? JSONObject)

        try server.send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        let ping = try XCTUnwrap(server.call("ping", version: nil)["result"] as? JSONObject)
        XCTAssertTrue(ping.isEmpty)
        let list = try XCTUnwrap(server.call("tools/list", version: nil)["result"] as? JSONObject)
        XCTAssertFalse(try XCTUnwrap(list["tools"] as? [JSONObject]).isEmpty)
        try server.finish()
    }

    func testBookInspectionAndExistingOutputProtection() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let source = try makePDF(in: workspace)
        let output = workspace.appendingPathComponent("Vorhanden.m4b")
        let existing = Data("Bestehendes Hörbuch".utf8)
        try existing.write(to: output)
        let server = try MCPTestProcess()

        let inspection = try complete(server.tool("inspect_book", arguments: ["sourcePath": source.path]))
        let book = try XCTUnwrap(inspection["structuredContent"] as? JSONObject)
        XCTAssertEqual((book["metadata"] as? JSONObject)?["title"] as? String, "MCP-Testbuch")
        XCTAssertEqual(book["format"] as? String, "PDF")
        XCTAssertEqual(book["chapterCount"] as? Int, 1)
        XCTAssertEqual(book["chapterTitles"] as? [String], ["Dokument"])
        XCTAssertFalse(String(describing: inspection).contains("Vertraulicher Sprechtext"))

        let relativePath = try complete(server.tool("inspect_book", arguments: ["sourcePath": "Testbuch.pdf"]))
        XCTAssertEqual(relativePath["isError"] as? Bool, true)

        let overwrite = try complete(server.tool("start_audiobook_export", arguments: [
            "sourcePath": source.path,
            "outputPath": output.path
        ]))
        XCTAssertEqual(overwrite["isError"] as? Bool, true)
        XCTAssertEqual(try Data(contentsOf: output), existing)
        try server.finish()
    }

    func testExportJobReportsImportFailureWithoutWritingOutput() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let source = workspace.appendingPathComponent("Defekt.epub")
        try Data("Unlesbare Datei".utf8).write(to: source)
        let output = workspace.appendingPathComponent("Export.m4b")
        let server = try MCPTestProcess()

        let started = try complete(server.tool("start_audiobook_export", arguments: [
            "sourcePath": source.path,
            "outputPath": output.path,
            "voiceModel": "compact"
        ]))
        var job = try XCTUnwrap(started["structuredContent"] as? JSONObject)
        let jobID = try XCTUnwrap(job["jobId"] as? String)
        XCTAssertEqual(job["status"] as? String, "running")
        let deadline = Date().addingTimeInterval(5)
        repeat {
            let polled = try complete(server.tool("get_audiobook_export", arguments: ["jobId": jobID]))
            job = try XCTUnwrap(polled["structuredContent"] as? JSONObject)
            if job["status"] as? String != "running" { break }
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < deadline
        XCTAssertEqual(job["jobId"] as? String, jobID)
        XCTAssertEqual(job["status"] as? String, "failed")
        XCTAssertFalse(try XCTUnwrap(job["message"] as? String).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))

        let unknown = try complete(server.tool("cancel_audiobook_export", arguments: ["jobId": UUID().uuidString]))
        XCTAssertEqual(unknown["isError"] as? Bool, true)
        try server.finish()
    }

    func testInspectBookAcceptsMarkdownAndDOCX() throws {
        let directory = try TextImportFixture.makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let markdown = try TextImportFixture.makeMarkdown(in: directory)
        let docx = try TextImportFixture.makeDOCX(in: directory)
        let server = try MCPTestProcess()

        let documents = [
            (markdown, "Markdown", TextImportFixture.markdownTitle, TextImportFixture.markdownChapters, "Die Geschichte endet."),
            (docx, "DOCX", TextImportFixture.docxTitle, TextImportFixture.docxChapters, TextImportFixture.docxBody)
        ]
        for (source, format, title, chapters, body) in documents {
            let inspection = try complete(server.tool("inspect_book", arguments: ["sourcePath": source.path]))
            let book = try XCTUnwrap(inspection["structuredContent"] as? JSONObject, "\(inspection)")
            XCTAssertEqual(book["format"] as? String, format)
            XCTAssertEqual(book["sourceName"] as? String, source.lastPathComponent)
            XCTAssertEqual((book["metadata"] as? JSONObject)?["title"] as? String, title)
            XCTAssertEqual(book["chapterTitles"] as? [String], chapters)
            XCTAssertEqual(book["chapterCount"] as? Int, chapters.count)
            XCTAssertFalse(String(describing: inspection).contains(body))
        }
        try server.finish()
    }

    func testEncoderPreservesOutputWhenDestinationAlreadyExistsAtPublication() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let audio = workspace.appendingPathComponent("Sprache.wav")
        try PCM.save([Float](repeating: 0.125, count: 24_000), to: audio)
        let destination = workspace.appendingPathComponent("Hörbuch.m4b")
        let original = Data("Die bestehende Datei".utf8)
        try original.write(to: destination)

        let chapter = RenderedChapter(title: "Kapitel", segments: [audio])
        let draft = Draft(book: Book(metadata: BookMetadata(title: "Testbuch"), chapters: [],
                                     sourceName: "Testbuch.pdf", format: .pdf))
        XCTAssertThrowsError(try AudiobookExport.write([chapter], for: draft, to: destination, existingFile: .fail)) { error in
            XCTAssertEqual((error as NSError).domain, NSPOSIXErrorDomain)
            XCTAssertEqual((error as NSError).code, Int(EEXIST))
        }
        XCTAssertEqual(try Data(contentsOf: destination), original)
        let remaining = try FileManager.default.contentsOfDirectory(atPath: workspace.path)
        XCTAssertEqual(Set(remaining), Set([audio.lastPathComponent, destination.lastPathComponent]))
    }

    private func complete(_ response: JSONObject, file: StaticString = #filePath, line: UInt = #line) throws -> JSONObject {
        let result = try XCTUnwrap(response["result"] as? JSONObject, "\(response)", file: file, line: line)
        XCTAssertEqual(result["resultType"] as? String, "complete", file: file, line: line)
        let meta = try XCTUnwrap(result["_meta"] as? JSONObject, file: file, line: line)
        let serverInfo = try XCTUnwrap(meta["io.modelcontextprotocol/serverInfo"] as? JSONObject, file: file, line: line)
        XCTAssertNotNil(serverInfo["name"] as? String, file: file, line: line)
        XCTAssertNotNil(serverInfo["version"] as? String, file: file, line: line)
        return result
    }

    private func rpcError(_ response: JSONObject, file: StaticString = #filePath, line: UInt = #line) throws -> JSONObject {
        try XCTUnwrap(response["error"] as? JSONObject, "\(response)", file: file, line: line)
    }

    private func makeWorkspace() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makePDF(in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("Testbuch.pdf")
        var bounds = CGRect(x: 0, y: 0, width: 480, height: 280)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &bounds, [kCGPDFContextTitle: "MCP-Testbuch"] as CFDictionary))
        let font = CTFontCreateWithName("Helvetica" as CFString, 26, nil)
        let text = NSAttributedString(string: "Vertraulicher Sprechtext", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font
        ])
        context.beginPDFPage(nil)
        context.textPosition = CGPoint(x: 32, y: 200)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        context.endPDFPage()
        context.closePDF()
        return url
    }
}

private typealias JSONObject = [String: Any]

private final class MCPTestProcess {
    static let currentVersion = "2026-07-28"

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var buffer = Data()
    private var nextID = 1

    init() throws {
        process.executableURL = try XCTUnwrap(Bundle.main.executableURL)
        process.arguments = ["--mcp"]
        // The XCTest injection setting belongs to this test host only.
        process.environment = ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("XCTest") && $0.key != "DYLD_INSERT_LIBRARIES"
        }
        _ = Darwin.fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.standardInput = input
        process.standardOutput = output
        try process.run()
    }

    deinit {
        try? input.fileHandleForWriting.close()
        if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
    }

    func send(_ message: JSONObject) throws {
        var frame = try JSONSerialization.data(withJSONObject: message)
        frame.append(0x0A)
        try input.fileHandleForWriting.write(contentsOf: frame)
    }

    func tool(_ name: String, arguments: JSONObject = [:]) throws -> JSONObject {
        try call("tools/call", params: ["name": name, "arguments": arguments])
    }

    func call(_ method: String, params: JSONObject = [:], version: String? = currentVersion) throws -> JSONObject {
        var params = params
        if let version {
            params["_meta"] = [
                "io.modelcontextprotocol/protocolVersion": version,
                "io.modelcontextprotocol/clientCapabilities": [:],
                "io.modelcontextprotocol/clientInfo": ["name": "BuchstimmeTests", "version": "1"]
            ] as JSONObject
        }
        let id = "request-\(nextID)"
        nextID += 1
        try send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        let response = try readResponse()
        XCTAssertEqual(response["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(response["id"] as? String, id)
        return response
    }

    func finish() throws {
        try input.fileHandleForWriting.close()
        let deadline = Date().addingTimeInterval(5)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        guard !process.isRunning else { throw Failure.shutdownTimeout }
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertTrue(buffer.isEmpty, "Unexpected stdout after the last reply")
        let descriptor = output.fileHandleForReading.fileDescriptor
        var ready = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        if Darwin.poll(&ready, 1, 0) > 0, ready.revents & Int16(POLLIN) != 0 {
            var byte: UInt8 = 0
            XCTAssertEqual(Darwin.read(descriptor, &byte, 1), 0, "Unexpected stdout before shutdown")
        }
    }

    private func readResponse() throws -> JSONObject {
        let descriptor = output.fileHandleForReading.fileDescriptor
        let deadline = DispatchTime.now().uptimeNanoseconds + 10_000_000_000
        while true {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let frame = buffer[..<newline]
                buffer.removeSubrange(...newline)
                return try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? JSONObject)
            }
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { throw Failure.responseTimeout }
            var ready = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let events = Darwin.poll(&ready, 1, Int32((deadline - now + 999_999) / 1_000_000))
            if events == 0 { throw Failure.responseTimeout }
            if events < 0 {
                if errno == EINTR { continue }
                throw Failure.read(errno)
            }
            var chunk = [UInt8](repeating: 0, count: 8_192)
            let count = chunk.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count == 0 { throw Failure.unexpectedEOF }
            if count < 0 {
                if errno == EINTR { continue }
                throw Failure.read(errno)
            }
            buffer.append(contentsOf: chunk.prefix(count))
        }
    }

    private enum Failure: Error {
        case responseTimeout
        case unexpectedEOF
        case shutdownTimeout
        case read(Int32)
    }
}
