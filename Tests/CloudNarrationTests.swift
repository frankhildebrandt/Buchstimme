import CoreGraphics
import Foundation
import XCTest
@testable import Buchstimme

final class CloudNarrationTests: XCTestCase {
    private func jpeg() throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        return try XCTUnwrap(CoverImage.jpeg(from: try XCTUnwrap(context.makeImage())))
    }

    private func section(jpeg: Data?) -> PreparationSection {
        let figure = BookFigure(number: 2, caption: "Temperatur im Tagesverlauf", jpeg: jpeg)
        let chapter = Chapter(title: "Messungen", text: "Ein kurzer Versuchsbericht.")
        return PreparationSection(chapter: chapter, index: 1, text: figure.caption, figure: figure)
    }

    private func payload(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testBothProvidersAttachTheCurrentFigureAndBoundNeighbouringText() throws {
        let bytes = try jpeg()
        var current = section(jpeg: bytes)
        current.previousContext = "NICHT SENDEN " + String(repeating: "a", count: 190) + " davor."
        current.nextContext = "Danach " + String(repeating: "b", count: 190) + " NICHT SENDEN"
        for provider in [PreparationProvider.openAI, .anthropic] {
            let cloud = CloudPreparation(provider: provider, model: "fixture", key: "fixture")
            let body = try payload(cloud.request(for: current, options: .init()))
            let messages = try XCTUnwrap(body[provider == .openAI ? "input" : "messages"] as? [[String: Any]])
            XCTAssertEqual(messages.count, 1)
            XCTAssertEqual(messages[0]["role"] as? String, "user")
            let blocks = try XCTUnwrap(messages[0]["content"] as? [[String: Any]])
            XCTAssertEqual(blocks.count, 2)
            let image = try XCTUnwrap(blocks.first { ($0["type"] as? String) == (provider == .openAI ? "input_image" : "image") })
            if provider == .openAI {
                XCTAssertEqual(image["image_url"] as? String, "data:image/jpeg;base64," + bytes.base64EncodedString())
                XCTAssertEqual(image["detail"] as? String, "high")
                XCTAssertEqual(body["store"] as? Bool, false)
            } else {
                let source = try XCTUnwrap(image["source"] as? [String: String])
                XCTAssertEqual(source, ["type": "base64", "media_type": "image/jpeg", "data": bytes.base64EncodedString()])
            }
            let json = try XCTUnwrap(blocks.compactMap { $0["text"] as? String }.first)
            let manuscript = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            XCTAssertEqual(manuscript["text"] as? String, current.text)
            XCTAssertEqual(manuscript["previousContext"] as? String, String(current.previousContext.suffix(180)))
            XCTAssertEqual(manuscript["nextContext"] as? String, String(current.nextContext.prefix(180)))
            XCTAssertFalse(json.contains("NICHT SENDEN"))
        }
    }

    func testDirectionsProseAndMissingImagesUseTextOnlyRequests() throws {
        let withImage = section(jpeg: try jpeg())
        let chapter = Chapter(title: "Messungen", text: "Es wird wärmer.")
        let prose = PreparationSection(chapter: chapter, index: 0, text: chapter.text)
        let directions = PreparationOptions(reviseText: false, directions: .everySection)
        for provider in [PreparationProvider.openAI, .anthropic] {
            let cloud = CloudPreparation(provider: provider, model: "fixture", key: "fixture")
            for (sample, options) in [(withImage, directions), (prose, PreparationOptions()), (section(jpeg: nil), PreparationOptions())] {
                let body = try payload(cloud.request(for: sample, options: options))
                if provider == .openAI {
                    XCTAssertNotNil(body["input"] as? String)
                } else {
                    let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
                    XCTAssertNotNil(messages.first?["content"] as? String)
                }
            }
        }
    }

    func testHeadingAndCaptionDecisionsRequireNoModel() async throws {
        let engine = mockEngine()
        let cloud = TextPreparationEngine.Backend.cloud(CloudPreparation(provider: .openAI, model: "fixture", key: "deny"))
        let chapter = Chapter(title: "Ergebnisse", text: "Ergebnisse")
        let heading = PreparationSection(chapter: chapter, index: 1, text: chapter.text, headingReading: "")
        let omission = try await engine.prepare(heading, using: cloud) { _, _ in }
        XCTAssertEqual(omission.text, "")
        XCTAssertEqual(omission.direction, "")
        XCTAssertNil(TextPreparationEngine.directEdit(for: heading, provider: .openAI,
                                                      options: .init(reviseText: false, directions: .everySection)))
        let figure = section(jpeg: try jpeg())
        let textOnly = PreparationOptions(reviseText: false, directions: .everySection)
        let local = try await engine.prepare(figure, using: .local) { _, _ in }
        XCTAssertEqual(local.text, figure.text)
        let captionCloud = TextPreparationEngine.Backend.cloud(CloudPreparation(provider: .openAI, model: "fixture", key: "caption"))
        let directions = try await engine.prepare(figure, using: captionCloud, options: textOnly) { _, _ in }
        XCTAssertEqual(directions.text, figure.text)
        XCTAssertEqual(directions.direction, "Lege eine kurze Pause vor der Beschriftung ein.")
        let noPixels = section(jpeg: nil)
        let caption = try await engine.prepare(noPixels, using: cloud) { _, _ in }
        XCTAssertEqual(caption.text, noPixels.text)
    }

    func testCloudUsesGroundedFigureOrCaptionAndReportsAPIError() async throws {
        let engine = mockEngine()
        let current = section(jpeg: try jpeg())
        let readable = TextPreparationEngine.Backend.cloud(CloudPreparation(provider: .openAI, model: "fixture", key: "readable"))
        let reading = try await engine.prepare(current, using: readable) { _, _ in }
        XCTAssertEqual(reading.text, "Die Temperatur steigt bis 12 Uhr.")
        XCTAssertEqual(reading.direction, "Kurz vor der Uhrzeit pausieren.")
        let uncertain = TextPreparationEngine.Backend.cloud(CloudPreparation(provider: .openAI, model: "fixture", key: "uncertain"))
        let edit = try await engine.prepare(current, using: uncertain) { _, _ in }
        XCTAssertEqual(edit.text, current.text)
        let unauthorized = TextPreparationEngine.Backend.cloud(CloudPreparation(provider: .openAI, model: "fixture", key: "deny"))
        do {
            _ = try await engine.prepare(current, using: unauthorized) { _, _ in }
            XCTFail("A cloud authorization error should reach the caller.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("401"))
        }
    }

    func testCopiedContextIsRejectedForProse() throws {
        let chapter = Chapter(title: "Zeit", text: "Der Morgen begann in völliger Stille am See.")
        var current = PreparationSection(chapter: chapter, index: 0, text: chapter.text)
        current.nextContext = "Ein kleiner Vogel sang im Wald."
        let text = current.text + " " + current.nextContext
        let response = try JSONSerialization.data(withJSONObject: ["text": text, "direction": "", "note": ""])
        XCTAssertThrowsError(try PreparationPrompt.edit(from: String(decoding: response, as: UTF8.self), for: current)) {
            XCTAssertTrue($0.localizedDescription.contains("benachbarten"))
        }
    }

    private func mockEngine() -> TextPreparationEngine {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FigureResponseStub.self]
        return TextPreparationEngine(session: URLSession(configuration: config))
    }
}

private final class FigureResponseStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let authorization = request.value(forHTTPHeaderField: "Authorization")
        let status = authorization == "Bearer deny" ? 401 : 200
        let edit: String
        switch authorization {
        case "Bearer readable":
            edit = #"{"canDescribeFigure":true,"text":"Die Temperatur steigt bis 12 Uhr.","direction":"Kurz vor der Uhrzeit pausieren.","note":"Kurvenverlauf beschrieben."}"#
        case "Bearer caption":
            edit = #"{"text":"Temperatur im Tagesverlauf","direction":"Lege eine kurze Pause vor der Beschriftung ein.","note":"Lesepause ergänzt."}"#
        default:
            edit = #"{"canDescribeFigure":false,"text":"Unbelegte Interpretation.","direction":"","note":""}"#
        }
        let body: [String: Any] = ["status": "completed", "output": [
            ["type": "message", "content": [["type": "output_text", "text": edit]]]
        ]]
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
