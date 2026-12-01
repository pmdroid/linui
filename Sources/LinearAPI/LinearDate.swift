import Foundation

enum LinearDate {
    static func parse(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) {
            return date
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: value)
    }

    /// A GraphQL `DateTime` value: UTC, ISO 8601, milliseconds.
    static func format(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }
}

enum LinearJSON {
    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            guard let date = LinearDate.parse(value) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Unrecognized date \(value)"
                )
            }
            return date
        }
        return decoder
    }
}

public struct LinearDecodingError: Error, Equatable, Sendable, LocalizedError {
    public var message: String

    public init(message: String) {
        self.message = message
    }

    public var errorDescription: String? {
        message
    }
}

func staticURL(_ string: String) -> URL {
    guard let url = URL(string: string) else {
        preconditionFailure("Invalid static URL \(string)")
    }
    return url
}

func optionalURL(from string: String?) -> URL? {
    guard let string, !string.isEmpty, let url = URL(string: string), url.scheme != nil else {
        return nil
    }
    return url
}
