import Foundation
import GitHubAPI

/// One reason an agent's reply isn't a valid review suggestion. `message`
/// is a sentence the correction prompt sends back to the agent.
public enum ReviewSuggestionProblem: Equatable, Hashable, Sendable {
    case notAnObject
    /// A required field is missing or empty. `field` is a JSON path such as
    /// `comments[1].body`.
    case missingField(String)
    case wrongType(field: String, expected: String)
    case unknownValue(field: String, value: String, allowed: [String])

    public var message: String {
        switch self {
        case .notAnObject:
            "The reply must be one JSON object."
        case let .missingField(field):
            "\(field) is missing or empty."
        case let .wrongType(field, expected):
            "\(field) must be \(expected)."
        case let .unknownValue(field, value, allowed):
            "\(field) is \"\(value)\"; use one of \(allowed.joined(separator: ", "))."
        }
    }
}

/// Why a reply was rejected: every problem found, not only the first.
public struct ReviewSuggestionValidationError: Error, Equatable, Sendable {
    public var problems: [ReviewSuggestionProblem]

    public init(problems: [ReviewSuggestionProblem]) {
        self.problems = problems
    }
}

extension ReviewSuggestionValidationError: LocalizedError {
    public var errorDescription: String? {
        let first = problems.first?.message ?? "The reply was empty."
        let more = problems.count > 1 ? " (\(problems.count - 1) more problems)" : ""
        return "The agent's review suggestion wasn't usable: \(first)\(more)"
    }
}

/// Turns the agent's JSON into a `ReviewSuggestion`, or rejects it.
///
/// Missing or unrecognized comment severities are kept as Other.
///
/// Inline comments are then anchored to the diff they were made for. A
/// comment on a path that isn't a changed file, on a line the diff doesn't
/// show on that side, or on a hunk the file doesn't have, is dropped and
/// counted in `droppedComments`: it's never moved to another line. Like
/// the existing validator, text is trimmed and clipped to the schema's limits.
public enum ReviewSuggestionValidator {
    public static func validate(
        _ value: JSONValue,
        diff: PullRequestDiff
    ) throws(ReviewSuggestionValidationError) -> ReviewSuggestion {
        try validate(value, files: diff.files)
    }

    public static func validate(
        _ value: JSONValue,
        files: [PullRequestFileDiff]
    ) throws(ReviewSuggestionValidationError) -> ReviewSuggestion {
        var reader = SuggestionReader(files: files)
        let suggestion = reader.read(value)
        guard reader.problems.isEmpty, let suggestion else {
            throw ReviewSuggestionValidationError(
                problems: reader.problems.isEmpty ? [.notAnObject] : reader.problems
            )
        }
        return suggestion
    }

    static func recover(_ reply: String, files: [PullRequestFileDiff]) -> ReviewSuggestion? {
        // ACP can return Markdown findings with path:line instead of JSON.
        let location =
            #/(?m)^[\t >*#0-9.\-]*(.*?)(?:^|[ (]`?|`)([^\s`()]+?):([LR]?)([0-9]+)(?:-[0-9]+)?[`)*\t :–—-]*/#
        let matches = reply.matches(of: location)
        let paths = Dictionary(grouping: files) { $0.id.split(separator: "/").last.map(String.init) ?? $0.id }
        var comments: [JSONValue] = []
        for (index, match) in matches.enumerated() {
            let path = String(match.2)
            let file = files.first { $0.id == path } ?? paths[path].flatMap { $0.count == 1 ? $0.first : nil }
            guard let file, let line = Int(match.4), line > 0 else { continue }
            let end = index + 1 < matches.count ? matches[index + 1].range.lowerBound : reply.endIndex
            let title = match.1
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "–—-")))
            let detail = reply[match.range.upperBound ..< end].trimmingCharacters(in: .whitespacesAndNewlines)
            let body = [title, detail].filter { !$0.isEmpty }.joined(separator: "\n")
            guard !body.isEmpty else { continue }
            comments.append([
                "path": .string(file.id),
                "line": .number(Double(line)),
                "side": .string(match.3 == "L" ? "LEFT" : "RIGHT"),
                "body": .string(body),
            ])
        }
        let suggestion = try? validate([
            "confidence": "low",
            "rationale": "Recovered inline comments from an unstructured reply.",
            "body": "",
            "comments": .array(comments),
        ], files: files)
        guard let suggestion, !suggestion.comments.isEmpty else { return nil }
        return suggestion
    }

    /// Where a suggested comment goes in `file`: `line` on `side`, or the
    /// first changed line of `hunk`. Nil when the diff doesn't show it.
    public static func anchor(
        in file: PullRequestFileDiff,
        line: Int?,
        side: DiffSide,
        hunk: Int?
    ) -> PatchAnchor? {
        if let line {
            let anchor = PatchAnchor(side: side, line: line)
            return file.contains(anchor) ? anchor : nil
        }
        guard let hunk, let found = file.content.hunks.first(where: { $0.id == hunk }) else {
            return nil
        }
        let changed = found.lines.first { $0.kind != .context } ?? found.lines.first
        return changed?.commentAnchor(in: .unified).flatMap { file.contains($0) ? $0 : nil }
    }
}

private struct SuggestionReader {
    let files: [String: PullRequestFileDiff]
    var problems: [ReviewSuggestionProblem] = []

    init(files: [PullRequestFileDiff]) {
        self.files = Dictionary(files.map { ($0.file.filename, $0) }, uniquingKeysWith: { first, _ in first })
    }

    mutating func read(_ value: JSONValue) -> ReviewSuggestion? {
        guard case let .object(root) = value else {
            problems.append(.notAnObject)
            return nil
        }
        let confidenceValue = choice(
            root["confidence"],
            field: "confidence",
            allowed: ReviewConfidence.allCases.map(\.rawValue)
        )
        let rationale = text(
            root["rationale"],
            field: "rationale",
            limit: ReviewSuggestionSchema.maxRationaleLength,
            required: true
        )
        let body = text(
            root["body"],
            field: "body",
            limit: ReviewSuggestionSchema.maxBodyLength,
            required: false
        )
        let read = comments(root["comments"])
        guard problems.isEmpty, let confidenceValue,
              let confidence = ReviewConfidence(rawValue: confidenceValue)
        else {
            return nil
        }
        return ReviewSuggestion(
            confidence: confidence,
            rationale: rationale ?? "",
            body: body ?? "",
            comments: read.kept,
            droppedComments: read.dropped
        )
    }

    // MARK: Comments

    private mutating func comments(_ value: JSONValue?) -> (kept: [SuggestedReviewComment], dropped: Int) {
        guard let entries = array(value, field: "comments") else {
            return ([], 0)
        }
        var kept: [SuggestedReviewComment] = []
        var dropped = 0
        for (offset, entry) in entries.enumerated() {
            guard let draft = comment(entry, field: "comments[\(offset)]") else {
                continue
            }
            let isDuplicate = kept
                .contains { $0.path == draft.path && $0.anchor == draft.anchor && $0.body == draft.body }
            guard let anchor = draft.anchor, !isDuplicate,
                  kept.count < ReviewSuggestionSchema.maxComments
            else {
                dropped += 1
                continue
            }
            kept.append(SuggestedReviewComment(
                id: offset,
                path: draft.path,
                anchor: anchor,
                body: draft.body,
                severity: draft.severity,
                summary: draft.summary
            ))
        }
        return (kept, dropped)
    }

    /// The comment as written, with its anchor in the diff if it has one.
    private mutating func comment(_ value: JSONValue, field: String) -> ReadComment? {
        guard case let .object(fields) = value else {
            problems.append(.wrongType(field: field, expected: "an object"))
            return nil
        }
        let path = text(fields["path"], field: "\(field).path", limit: 4096, required: true)
        let body = text(
            fields["body"],
            field: "\(field).body",
            limit: ReviewSuggestionSchema.maxCommentLength,
            required: true
        )
        let line = optionalInt(fields["line"], field: "\(field).line", minimum: 1)
        let hunk = optionalInt(fields["hunk"], field: "\(field).hunk", minimum: 0)
        var side = DiffSide.right
        if let raw = fields["side"], raw != .null {
            if let parsed = raw.stringValue.flatMap({ DiffSide(rawValue: $0.uppercased()) }) {
                side = parsed
            } else {
                problems.append(.unknownValue(
                    field: "\(field).side",
                    value: describe(raw),
                    allowed: ["RIGHT", "LEFT"]
                ))
            }
        }
        guard let path, let body else {
            return nil
        }
        let anchor = files[path].flatMap {
            ReviewSuggestionValidator.anchor(in: $0, line: line, side: side, hunk: hunk)
        }
        let severity = fields["severity"]?.stringValue?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ReadComment(
            path: path,
            body: body,
            anchor: anchor,
            severity: severity.flatMap(ReviewCommentSeverity.init(rawValue:)) ?? .other,
            summary: fields["summary"]?.stringValue
        )
    }

    private struct ReadComment {
        var path: String
        var body: String
        var anchor: PatchAnchor?
        var severity: ReviewCommentSeverity
        var summary: String?
    }

    // MARK: Values

    private mutating func choice(_ value: JSONValue?, field: String, allowed: [String]) -> String? {
        guard let raw = string(value, field: field) else {
            return nil
        }
        let normalized = raw.trimmingCharacters(in: .whitespaces).lowercased()
        guard allowed.contains(normalized) else {
            problems.append(.unknownValue(field: field, value: raw, allowed: allowed))
            return nil
        }
        return normalized
    }

    private mutating func text(_ value: JSONValue?, field: String, limit: Int, required: Bool) -> String? {
        if !required, value == nil || value == .null {
            return ""
        }
        guard let raw = string(value, field: field) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if required, trimmed.isEmpty {
            problems.append(.missingField(field))
            return nil
        }
        return String(trimmed.prefix(limit))
    }

    private mutating func string(_ value: JSONValue?, field: String) -> String? {
        guard let value, value != .null else {
            problems.append(.missingField(field))
            return nil
        }
        guard let string = value.stringValue else {
            problems.append(.wrongType(field: field, expected: "a string"))
            return nil
        }
        return string
    }

    private mutating func array(_ value: JSONValue?, field: String) -> [JSONValue]? {
        guard let value, value != .null else {
            problems.append(.missingField(field))
            return nil
        }
        guard let values = value.arrayValue else {
            problems.append(.wrongType(field: field, expected: "an array"))
            return nil
        }
        return values
    }

    private mutating func optionalInt(_ value: JSONValue?, field: String, minimum: Int) -> Int? {
        guard let value, value != .null else {
            return nil
        }
        guard let int = value.intValue, int >= minimum else {
            problems.append(.wrongType(field: field, expected: "a whole number from \(minimum)"))
            return nil
        }
        return int
    }

    private func describe(_ value: JSONValue) -> String {
        value.stringValue ?? (try? value.encoded()).flatMap { String(bytes: $0, encoding: .utf8) } ?? "?"
    }
}
