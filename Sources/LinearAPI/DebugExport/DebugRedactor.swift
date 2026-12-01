import Crypto
import Foundation
import LinUICore

/// Removes secrets from everything a debug export writes, and by default
/// replaces names and email addresses with short hashes.
///
/// Always removed, whatever the options: OAuth and GitHub tokens, bearer
/// values, `Authorization`, `Cookie` and `Set-Cookie` headers, and any JSON
/// key that names a secret (`access_token`, `refreshToken`, `password`, …).
///
/// With `hashPersonalData`, `displayName` and `email` values, a person's
/// `name`, email addresses inside text, and every known name inside text
/// (the row summary "Maya Chen commented", comment bodies) become
/// `person-1a2b3c4d` / `email-1a2b3c4d`. The same input always gives the same
/// hash, so rows by one person still line up.
public struct DebugRedactor: Sendable {
    public static let redacted = "[redacted]"

    public var hashPersonalData: Bool
    /// Names to replace inside free text, longest first.
    private var names: [String] = []

    /// - Parameter names: display names to hash inside text as well; see
    ///   `personalNames(in:)`.
    public init(hashPersonalData: Bool, names: Set<String> = []) {
        self.hashPersonalData = hashPersonalData
        self.names = names
            .filter { $0.count >= 3 && $0 != InboxPlaceholder.actor.displayName }
            .sorted { $0.count == $1.count ? $0 < $1 : $0.count > $1.count }
    }

    // MARK: - JSON

    public func redact(_ json: DebugJSON) -> DebugJSON {
        redact(json, parentKey: nil)
    }

    private func redact(_ json: DebugJSON, parentKey: String?) -> DebugJSON {
        switch json {
        case let .string(value):
            return .string(redact(text: value))
        case let .array(values):
            return .array(values.map { redact($0, parentKey: parentKey) })
        case let .object(fields):
            var result: [String: DebugJSON] = [:]
            for (key, value) in fields {
                result[key] = redact(value, key: key, parentKey: parentKey)
            }
            return .object(result)
        default:
            return json
        }
    }

    private func redact(_ value: DebugJSON, key: String, parentKey: String?) -> DebugJSON {
        if Self.isSecretKey(key) {
            return value == .null ? .null : .string(Self.redacted)
        }
        // The placeholder actor is LinUI's, and the export exists to show it.
        if hashPersonalData, case let .string(text) = value, Self.isPersonalKey(key, parentKey: parentKey),
           text != InboxPlaceholder.actor.displayName
        {
            return .string(Self.hash(text, kind: key.lowercased() == "email" ? "email" : "person"))
        }
        return redact(value, parentKey: key)
    }

    // MARK: - Text

    /// Scrubs tokens and secret headers from free text (log lines, a body
    /// that isn't JSON), and hashes names and emails when asked to.
    public func redact(text: String) -> String {
        var result = text
        for rule in Self.secretRules {
            result = rule.replacing(in: result)
        }
        guard hashPersonalData else {
            return result
        }
        result = Self.emailRule.replacingMatches(in: result) { Self.hash($0, kind: "email") }
        for name in names where result.contains(name) {
            result = result.replacingOccurrences(of: name, with: Self.hash(name, kind: "person"))
        }
        return result
    }

    /// Headers with `Authorization`, `Cookie` and the like redacted; the rest scrubbed as text.
    public func redact(headers: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for (name, value) in headers {
            result[name] = Self.isSecretKey(name) ? Self.redacted : redact(text: value)
        }
        return result
    }

    // MARK: - Names

    /// Display names and people's names in a JSON value, to hash inside text.
    public static func personalNames(in json: DebugJSON) -> Set<String> {
        var names: Set<String> = []
        collectNames(in: json, parentKey: nil, into: &names)
        return names
    }

    private static func collectNames(in json: DebugJSON, parentKey: String?, into names: inout Set<String>) {
        switch json {
        case let .array(values):
            for value in values {
                collectNames(in: value, parentKey: parentKey, into: &names)
            }
        case let .object(fields):
            for (key, value) in fields {
                if case let .string(text) = value, isPersonalKey(key, parentKey: parentKey),
                   key.lowercased() != "email"
                {
                    names.insert(text)
                }
                collectNames(in: value, parentKey: key, into: &names)
            }
        default:
            break
        }
    }

    // MARK: - Rules

    static func hash(_ value: String, kind: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        let hex = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        return "\(kind)-\(hex)"
    }

    /// Keys whose value is a credential, compared without case, `-` or `_`.
    static func isSecretKey(_ key: String) -> Bool {
        let normalized = key.lowercased().filter { $0 != "-" && $0 != "_" }
        return secretKeys.contains(normalized)
    }

    private static let secretKeys: Set<String> = [
        "authorization", "proxyauthorization", "cookie", "setcookie",
        "accesstoken", "refreshtoken", "idtoken", "token", "bearer",
        "clientsecret", "codeverifier", "password", "secret", "apikey",
        "xapikey", "privatekey",
    ]

    /// `displayName` and `email` anywhere; `name` only on a person
    /// (projects, teams, labels and integrations keep theirs).
    static func isPersonalKey(_ key: String, parentKey: String?) -> Bool {
        switch key {
        case "displayName", "email":
            true
        case "name":
            parentKey.map(personParents.contains) ?? false
        default:
            false
        }
    }

    private static let personParents: Set<String> = [
        "actor", "externalUserActor", "user", "users", "creator", "assignee", "author", "subscriber",
    ]

    private static let secretRules: [TextRule] = [
        // Header lines, in logs or pasted requests.
        TextRule(
            #"(?im)^(\s*"?(?:proxy-)?(?:authorization|cookie|set-cookie)"?\s*[:=]\s*).*$"#,
            "$1[redacted]"
        ),
        TextRule(#"(?i)\bBearer\s+[A-Za-z0-9._~+/=-]+"#, "Bearer [redacted]"),
        // Linear OAuth and API keys, GitHub token families.
        TextRule(#"\blin_(?:oauth|api|refresh)_[A-Za-z0-9_]+"#, "[redacted-token]"),
        TextRule(#"\bgh[pousr]_[A-Za-z0-9]{16,}"#, "[redacted-token]"),
        TextRule(#"\bgithub_pat_[A-Za-z0-9_]{20,}"#, "[redacted-token]"),
        // key=value and "key": "value" pairs in text.
        TextRule(
            #"(?i)\b(access_token|refresh_token|id_token|client_secret|code_verifier|token|code)=[^&\s"]+"#,
            "$1=[redacted]"
        ),
        TextRule(
            #"(?i)("(?:access_?token|refresh_?token|id_?token|client_?secret|code_?verifier|password)"\s*:\s*)"#
                + #""[^"]*""#,
            "$1\"[redacted]\""
        ),
    ]

    private static let emailRule = TextRule(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "")
}

/// One regular expression and its template.
private struct TextRule: @unchecked Sendable {
    // NSRegularExpression is immutable and documented as thread-safe.
    let regex: NSRegularExpression
    let template: String

    init(_ pattern: String, _ template: String) {
        // The patterns are literals; a typo should fail every test at once.
        // swiftlint:disable:next force_try
        regex = try! NSRegularExpression(pattern: pattern)
        self.template = template
    }

    func replacing(in text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }

    func replacingMatches(in text: String, with transform: (String) -> String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        var result = text
        for match in regex.matches(in: text, range: range).reversed() {
            guard let swiftRange = Range(match.range, in: result) else {
                continue
            }
            result.replaceSubrange(swiftRange, with: transform(String(result[swiftRange])))
        }
        return result
    }
}
