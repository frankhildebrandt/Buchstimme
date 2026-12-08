import Darwin
import Foundation

@MainActor
final class MCPServer {
    private enum RequestID: Hashable {
        case string(String)
        case integer(Int64)

        init?(_ value: MCPValue?) {
            switch value {
            case .string(let string): self = .string(string)
            case .integer(let integer): self = .integer(integer)
            default: return nil
            }
        }

        var value: MCPValue {
            switch self {
            case .string(let string): .string(string)
            case .integer(let integer): .integer(integer)
            }
        }
    }

    private enum LegacyState { case inactive, initializing, ready }

    private static let currentVersion = "2026-07-28"
    private static let legacyVersion = "2025-11-25"
    private static let versions = [currentVersion, legacyVersion].map(MCPValue.string)
    private static let versionKey = "io.modelcontextprotocol/protocolVersion"
    private static let capabilitiesKey = "io.modelcontextprotocol/clientCapabilities"
    private static let clientInfoKey = "io.modelcontextprotocol/clientInfo"
    private static let capabilities = MCPValue.object(["tools": .object([:])])
    private static let cacheHints: [String: MCPValue] = ["ttlMs": .integer(300_000), "cacheScope": .string("public")]
    private static let instructions = "Inspect a local PDF, EPUB, Markdown, or DOCX document or start a local M4B export. Use the returned job ID to check progress or cancel the export."

    private let output: FileHandle
    private let audiobooks = MCPAudiobooks()
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()
    private let serverInfo: MCPValue = .object([
        "name": .string("buchstimme"),
        "title": .string("Buchstimme"),
        "version": .string(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
    ])
    private var legacyState = LegacyState.inactive
    private var pending: [RequestID: Task<Void, Never>] = [:]
    private let clock = ContinuousClock()
    private var recentCalls: [ContinuousClock.Instant] = []
    private var outputFailed = false

    private init(output: FileHandle) {
        self.output = output
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    }

    static func run() async throws {
        // MLX and its model loader can print directly to stdout during an export.
        let descriptor = fcntl(STDOUT_FILENO, F_DUPFD_CLOEXEC, STDERR_FILENO + 1)
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard dup2(STDERR_FILENO, STDOUT_FILENO) >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        signal(SIGPIPE, SIG_IGN)

        let server = MCPServer(output: output)
        do {
            try await server.readRequests()
        } catch {
            server.cancelWork()
            throw error
        }
        server.cancelWork()
        // Let cooperative cancellation clean up, including when a client disconnects mid-export.
        let deadline = ContinuousClock.now + .seconds(1)
        while !server.audiobooks.isIdle, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    private func readRequests() async throws {
        let lineLimit = 1_048_576
        var line = Data()
        var oversized = false
        for try await byte in FileHandle.standardInput.bytes {
            guard !outputFailed else { break }
            if byte == 0x0A {
                if oversized {
                    error(nil, code: -32600, message: "MCP message exceeds 1 MiB")
                } else {
                    receive(line)
                }
                line.removeAll(keepingCapacity: true)
                oversized = false
            } else if line.count < lineLimit {
                line.append(byte)
            } else {
                oversized = true
            }
        }
    }

    private func cancelWork() {
        for task in pending.values { task.cancel() }
        pending.removeAll()
        audiobooks.shutdown()
    }

    private func receive(_ line: Data) {
        guard let value = try? decoder.decode(MCPValue.self, from: line) else {
            error(nil, code: -32700, message: "Parse error")
            return
        }
        let message = value.objectValue
        let id = RequestID(message?["id"])
        guard let message, message["jsonrpc"] == .string("2.0") else {
            error(id, code: -32600, message: "Invalid request")
            return
        }
        guard let method = message["method"]?.stringValue else {
            if message["result"] == nil, message["error"] == nil {
                error(id, code: -32600, message: "Invalid request")
            }
            return
        }
        let params = message["params"]?.objectValue ?? [:]
        if message["id"] == nil {
            if message["params"] == nil || message["params"]?.objectValue != nil {
                receiveNotification(method, params: params)
            }
            return
        }
        guard let id else {
            error(nil, code: -32600, message: "Request ID must be a string or an integer")
            return
        }
        // A duplicate ID cannot be answered without also matching the original pending request.
        guard pending[id] == nil else { return }
        guard message["params"] == nil || message["params"]?.objectValue != nil else {
            error(id, code: -32602, message: "Params must be an object")
            return
        }

        let meta = params["_meta"]?.objectValue ?? [:]
        let modern = method == "server/discover" || [Self.versionKey, Self.capabilitiesKey, Self.clientInfoKey]
            .contains { meta[$0] != nil }
        if modern {
            guard let requested = meta[Self.versionKey]?.stringValue, meta[Self.capabilitiesKey]?.objectValue != nil,
                  meta[Self.clientInfoKey] == nil || Self.validImplementation(meta[Self.clientInfoKey]) else {
                error(id, code: -32602, message: "Per-request protocolVersion and clientCapabilities are required")
                return
            }
            guard requested == Self.currentVersion else {
                error(id, code: -32022, message: "Unsupported protocol version", data: .object([
                    "supported": .array(Self.versions), "requested": .string(requested)
                ]))
                return
            }
        } else {
            if method == "initialize" {
                initialize(id, params: params)
                return
            }
            if method == "ping" {
                result(id, fields: [:], modern: false)
                return
            }
            guard legacyState == .ready else {
                error(id, code: -32602, message: "Provide per-request MCP metadata or complete the initialize handshake")
                return
            }
        }

        switch method {
        case "server/discover":
            var fields = Self.cacheHints
            fields["supportedVersions"] = .array(Self.versions)
            fields["capabilities"] = Self.capabilities
            fields["instructions"] = .string(Self.instructions)
            result(id, fields: fields, modern: true)
        case "tools/list":
            guard params["cursor"] == nil else {
                error(id, code: -32602, message: "Invalid cursor")
                return
            }
            var fields = modern ? Self.cacheHints : [:]
            fields["tools"] = .array(MCPAudiobooks.tools)
            result(id, fields: fields, modern: modern)
        case "tools/call":
            call(id, params: params, modern: modern)
        default:
            error(id, code: -32601, message: "Method not found")
        }
    }

    private func initialize(_ id: RequestID, params: [String: MCPValue]) {
        guard legacyState == .inactive, params["protocolVersion"]?.stringValue != nil,
              params["capabilities"]?.objectValue != nil, Self.validImplementation(params["clientInfo"]) else {
            error(id, code: -32602, message: "Invalid initialize request")
            return
        }
        legacyState = .initializing
        result(id, fields: [
            "protocolVersion": .string(Self.legacyVersion),
            "capabilities": Self.capabilities,
            "serverInfo": serverInfo,
            "instructions": .string(Self.instructions)
        ], modern: false)
    }

    private static func validImplementation(_ value: MCPValue?) -> Bool {
        let info = value?.objectValue
        return info?["name"]?.stringValue != nil && info?["version"]?.stringValue != nil
    }

    private func receiveNotification(_ method: String, params: [String: MCPValue]) {
        switch method {
        case "notifications/initialized" where legacyState == .initializing:
            legacyState = .ready
        case "notifications/cancelled":
            if let id = RequestID(params["requestId"]) { pending.removeValue(forKey: id)?.cancel() }
        default:
            break
        }
    }

    private func call(_ id: RequestID, params: [String: MCPValue], modern: Bool) {
        guard let name = params["name"]?.stringValue,
              params["arguments"] == nil || params["arguments"]?.objectValue != nil else {
            error(id, code: -32602, message: "Tool calls require a name and object arguments")
            return
        }
        guard MCPAudiobooks.tools.contains(where: { $0.objectValue?["name"] == .string(name) }) else {
            error(id, code: -32602, message: "Unknown tool: \(name)")
            return
        }
        let now = clock.now
        recentCalls.removeAll { $0.duration(to: now) >= .seconds(1) }
        guard pending.count < 8, recentCalls.count < 30 else {
            result(id, fields: toolError("Too many tool calls. Wait briefly and try again."), modern: modern)
            return
        }
        recentCalls.append(now)
        let arguments = params["arguments"]?.objectValue ?? [:]
        pending[id] = Task { [self] in
            guard !Task.isCancelled else { return }
            let fields: [String: MCPValue]
            do {
                let structured = MCPValue.object(try await audiobooks.call(name, arguments: arguments))
                let json = String(decoding: try encoder.encode(structured), as: UTF8.self)
                fields = ["structuredContent": structured, "content": textContent(json)]
            } catch {
                fields = toolError(error.localizedDescription)
            }
            guard !Task.isCancelled else { return }
            pending.removeValue(forKey: id)
            result(id, fields: fields, modern: modern)
        }
    }

    private func textContent(_ message: String) -> MCPValue {
        .array([.object(["type": .string("text"), "text": .string(message)])])
    }

    private func toolError(_ message: String) -> [String: MCPValue] {
        ["content": textContent(message), "isError": .bool(true)]
    }

    private func result(_ id: RequestID, fields: [String: MCPValue], modern: Bool) {
        var fields = fields
        if modern {
            fields["resultType"] = .string("complete")
            fields["_meta"] = .object(["io.modelcontextprotocol/serverInfo": serverInfo])
        }
        write(["id": id.value, "result": .object(fields)])
    }

    private func error(_ id: RequestID?, code: Int64, message: String, data: MCPValue? = nil) {
        var fields: [String: MCPValue] = ["code": .integer(code), "message": .string(message)]
        fields["data"] = data
        var reply: [String: MCPValue] = ["error": .object(fields)]
        reply["id"] = id?.value
        write(reply)
    }

    private func write(_ message: [String: MCPValue]) {
        guard !outputFailed else { return }
        var frame = message
        frame["jsonrpc"] = .string("2.0")
        do {
            var data = try encoder.encode(frame)
            data.append(0x0A)
            try output.write(contentsOf: data)
        } catch {
            outputFailed = true
        }
    }
}
