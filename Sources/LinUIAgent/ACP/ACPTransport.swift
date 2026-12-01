import Foundation

/// The byte pipe under an ACP connection. ACP over stdio is newline-delimited
/// JSON-RPC: every message is one line of JSON.
///
/// `ProcessTransport` runs the agent as a child process; tests use an
/// in-memory transport with a scripted agent.
public protocol ACPTransport: AnyObject, Sendable {
    /// Starts the agent. The stream yields each line it writes, without the
    /// newline, and ends when it exits: with `AgentError.agentExited`, or
    /// without an error after `close()`.
    func open() throws -> AsyncThrowingStream<Data, any Error>

    /// Writes one message. `line` has no trailing newline; the transport adds it.
    func send(_ line: Data) throws

    /// Stops the agent. Safe to call more than once.
    func close()
}

/// Cuts a byte stream into newline-delimited messages. A trailing `\r` is
/// dropped and blank lines are skipped.
struct LineSplitter {
    private var buffer = Data()

    /// Adds `data` and returns every line it completed.
    mutating func append(_ data: Data) -> [Data] {
        buffer.append(data)
        var lines: [Data] = []
        var start = buffer.startIndex
        while let newline = buffer[start...].firstIndex(of: 0x0A) {
            appendLine(buffer[start ..< newline], to: &lines)
            start = buffer.index(after: newline)
        }
        buffer = Data(buffer[start...])
        return lines
    }

    /// The last line when the stream ended without a newline.
    mutating func finish() -> [Data] {
        var lines: [Data] = []
        appendLine(buffer[...], to: &lines)
        buffer = Data()
        return lines
    }

    private func appendLine(_ bytes: Data.SubSequence, to lines: inout [Data]) {
        var line = bytes
        if line.last == 0x0D {
            line = line.dropLast()
        }
        if !line.isEmpty {
            lines.append(Data(line))
        }
    }
}

/// A JSON-RPC error object: what LinUI answers agent requests it doesn't
/// support with, and what the agent answers failed requests with.
struct JSONRPCError: Error, Equatable {
    var code: Int
    var message: String
    var data: JSONValue?

    static let methodNotFoundCode = -32601
    static let invalidParamsCode = -32602
    /// ACP's "Authentication required".
    static let authRequiredCode = -32000

    static func methodNotFound(_ method: String) -> JSONRPCError {
        JSONRPCError(code: methodNotFoundCode, message: "Method not found: \(method)")
    }

    var json: JSONValue {
        var fields: [String: JSONValue] = ["code": .number(Double(code)), "message": .string(message)]
        if let data {
            fields["data"] = data
        }
        return .object(fields)
    }

    init(code: Int, message: String, data: JSONValue? = nil) {
        self.code = code
        self.message = message
        self.data = data
    }

    init?(_ json: JSONValue?) {
        guard let json, let code = json["code"]?.intValue else {
            return nil
        }
        self.init(code: code, message: json["message"]?.stringValue ?? "", data: json["data"])
    }

    /// The `AgentError` a caller sees.
    var agentError: AgentError {
        if code == Self.authRequiredCode {
            return .authenticationRequired(message: message)
        }
        return .agentFailed(code: code, message: message)
    }
}

/// One parsed incoming line.
enum JSONRPCMessage: Equatable {
    case request(id: JSONValue, method: String, params: JSONValue)
    case notification(method: String, params: JSONValue)
    case response(id: JSONValue, result: Result<JSONValue, JSONRPCError>)

    init(line: Data) throws(AgentError) {
        guard let json = try? JSONValue(data: line), case .object = json else {
            let text = String(bytes: line.prefix(200), encoding: .utf8) ?? "\(line.count) bytes"
            throw AgentError.protocolViolation("not a JSON-RPC message: \(text)")
        }
        let id = json["id"]
        if let method = json["method"]?.stringValue {
            let params = json["params"] ?? .null
            if let id, id != .null {
                self = .request(id: id, method: method, params: params)
            } else {
                self = .notification(method: method, params: params)
            }
            return
        }
        guard let id else {
            throw AgentError.protocolViolation("a message without id or method")
        }
        if let error = JSONRPCError(json["error"]) {
            self = .response(id: id, result: .failure(error))
        } else {
            self = .response(id: id, result: .success(json["result"] ?? .null))
        }
    }

    static func encodeRequest(id: Int, method: String, params: JSONValue) throws -> Data {
        try JSONValue.object([
            "jsonrpc": "2.0",
            "id": .number(Double(id)),
            "method": .string(method),
            "params": params,
        ]).encoded()
    }

    static func encodeNotification(method: String, params: JSONValue) throws -> Data {
        try JSONValue.object(["jsonrpc": "2.0", "method": .string(method), "params": params]).encoded()
    }

    static func encodeResponse(id: JSONValue, result: Result<JSONValue, JSONRPCError>) throws -> Data {
        switch result {
        case let .success(value):
            try JSONValue.object(["jsonrpc": "2.0", "id": id, "result": value]).encoded()
        case let .failure(error):
            try JSONValue.object(["jsonrpc": "2.0", "id": id, "error": error.json]).encoded()
        }
    }
}
