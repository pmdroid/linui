import Foundation

/// Any JSON value, for debug exports: raw GraphQL nodes keep every key
/// Linear sent, including ones LinUI's models don't have.
public enum DebugJSON: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([DebugJSON])
    case object([String: DebugJSON])

    /// Parses JSON text. Throws when `data` isn't one JSON value.
    public init(data: Data) throws {
        self = try JSONDecoder().decode(DebugJSON.self, from: data)
    }

    /// The JSON of an `Encodable` value, with ISO 8601 dates.
    public init(encoding value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try self.init(data: encoder.encode(value))
    }

    public subscript(key: String) -> DebugJSON? {
        guard case let .object(fields) = self else {
            return nil
        }
        return fields[key]
    }

    public var stringValue: String? {
        guard case let .string(value) = self else {
            return nil
        }
        return value
    }

    public var arrayValue: [DebugJSON]? {
        guard case let .array(values) = self else {
            return nil
        }
        return values
    }

    public var objectValue: [String: DebugJSON]? {
        guard case let .object(fields) = self else {
            return nil
        }
        return fields
    }

    /// Pretty-printed JSON with sorted keys, so exports diff cleanly.
    public func encoded(pretty: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty
            ? [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
            : [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Every string in the value, keys excluded.
    func mapStrings(_ transform: (String) -> String) -> DebugJSON {
        switch self {
        case let .string(value):
            .string(transform(value))
        case let .array(values):
            .array(values.map { $0.mapStrings(transform) })
        case let .object(fields):
            .object(fields.mapValues { $0.mapStrings(transform) })
        default:
            self
        }
    }
}

extension DebugJSON: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([DebugJSON].self) {
            self = .array(value)
        } else {
            self = try .object(container.decode([String: DebugJSON].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case let .bool(value):
            try container.encode(value)
        case let .int(value):
            try container.encode(value)
        case let .double(value):
            try container.encode(value)
        case let .string(value):
            try container.encode(value)
        case let .array(values):
            try container.encode(values)
        case let .object(fields):
            try container.encode(fields)
        }
    }
}
