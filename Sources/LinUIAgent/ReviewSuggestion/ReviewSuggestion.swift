import Foundation
import GitHubAPI

/// What the agent suggests doing with a pull request. It maps onto the
/// review bar's buttons (`ReviewEvent`); the user still presses one.
public enum ReviewVerdict: String, CaseIterable, Codable, Sendable {
    case approve
    case comment
    case requestChanges = "request_changes"

    public var event: ReviewEvent {
        switch self {
        case .approve: .approve
        case .comment: .comment
        case .requestChanges: .requestChanges
        }
    }

    public var title: String {
        event.label
    }

    /// The SF Symbol inbox and menu bar rows show for a cached suggestion.
    public var symbolName: String {
        switch self {
        case .approve: "checkmark.circle"
        case .comment: "text.bubble"
        case .requestChanges: "exclamationmark.triangle"
        }
    }
}

public enum ReviewConfidence: String, CaseIterable, Codable, Sendable {
    case low
    case medium
    case high

    public var title: String {
        switch self {
        case .low: "Low confidence"
        case .medium: "Medium confidence"
        case .high: "High confidence"
        }
    }
}

public enum ReviewCommentSeverity: String, CaseIterable, Codable, Sendable {
    case blocking
    case shouldFix = "should_fix"
    case question
    case nit
    case other

    static let outputValues = allCases.filter { $0 != .other }.map(\.rawValue)

    public var startsExpanded: Bool {
        self != .nit && self != .other
    }
}

public struct ReviewSuggestionSection: Equatable, Identifiable, Sendable {
    public var id: ReviewCommentSeverity {
        severity
    }

    public let severity: ReviewCommentSeverity
    public let comments: [SuggestedReviewComment]

    public static func grouped(
        _ comments: [SuggestedReviewComment],
        fileOrder: [String]
    ) -> [Self] {
        let rank = Dictionary(
            fileOrder.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: min
        )
        let groups = Dictionary(grouping: comments, by: \.severity)
        return ReviewCommentSeverity.allCases.compactMap { severity in
            guard let comments = groups[severity] else { return nil }
            let sorted = comments.sorted {
                (rank[$0.path] ?? Int.max, $0.line, $0.id) < (rank[$1.path] ?? Int.max, $1.line, $1.id)
            }
            return Self(severity: severity, comments: sorted)
        }
    }
}

/// An inline comment the agent suggests, on a line that exists in the diff
/// it was checked against (`ReviewSuggestionValidator`).
public struct SuggestedReviewComment: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// Stable within one suggestion: its position in the agent's list.
    public var id: Int
    public var path: String
    public var side: DiffSide
    public var line: Int
    public var body: String

    private var severityValue: String?
    public var summary: String?

    public var severity: ReviewCommentSeverity {
        severityValue.flatMap(ReviewCommentSeverity.init(rawValue:)) ?? .other
    }

    private enum CodingKeys: String, CodingKey {
        case id, path, side, line, body, summary
        case severityValue = "severity"
    }

    public init(
        id: Int,
        path: String,
        anchor: PatchAnchor,
        body: String,
        severity: ReviewCommentSeverity = .other,
        summary: String? = nil
    ) {
        self.id = id
        self.path = path
        side = anchor.side
        line = anchor.line
        self.body = body
        severityValue = severity.rawValue
        self.summary = summary
    }

    public var displaySummary: String {
        let line = (summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let first = (line.isEmpty ? body : line).prefix { !$0.isNewline }
        let limit = ReviewSuggestionSchema.maxSummaryLength
        return first.count > limit ? String(first.prefix(limit - 1)) + "…" : String(first)
    }

    public var anchor: PatchAnchor {
        PatchAnchor(side: side, line: line)
    }

    /// `ConflictResolver.swift:46`, or `:L46` for a line of the base version.
    public var caption: String {
        let file = path.split(separator: "/").last.map(String.init) ?? path
        return "\(file):\(side == .left ? "L" : "")\(line)"
    }
}

/// A suggested review for one pull request head: a verdict with its
/// confidence and one-line rationale, a review body in the user's voice,
/// and inline comments.
public struct ReviewSuggestion: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var confidence: ReviewConfidence
    public var rationale: String
    public var body: String
    public var comments: [SuggestedReviewComment]
    /// Comments the agent wrote whose path or line isn't in the diff. They
    /// are left out rather than shown on the wrong line.
    public var droppedComments: Int

    public init(
        schemaVersion: Int = ReviewSuggestionSchema.version,
        confidence: ReviewConfidence,
        rationale: String,
        body: String,
        comments: [SuggestedReviewComment] = [],
        droppedComments: Int = 0
    ) {
        self.schemaVersion = schemaVersion
        self.confidence = confidence
        self.rationale = rationale
        self.body = body
        self.comments = comments
        self.droppedComments = droppedComments
    }

    public var verdict: ReviewVerdict {
        if comments.contains(where: { $0.severity == .blocking }) {
            return .requestChanges
        }
        return comments.isEmpty ? .approve : .comment
    }

    public var badge: ReviewSuggestionBadge {
        ReviewSuggestionBadge(verdict: verdict, rationale: rationale)
    }
}

/// The small verdict icon on inbox and menu bar rows, with the rationale as
/// its tooltip.
public struct ReviewSuggestionBadge: Equatable, Hashable, Sendable {
    public var verdict: ReviewVerdict
    public var rationale: String

    public init(verdict: ReviewVerdict, rationale: String) {
        self.verdict = verdict
        self.rationale = rationale
    }

    public var symbolName: String {
        verdict.symbolName
    }

    /// The tooltip: the one-line rationale.
    public var help: String {
        rationale
    }

    public var accessibilityLabel: String {
        "Suggested: \(verdict.title). \(rationale)"
    }
}
