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

/// An inline comment the agent suggests, on a line that exists in the diff
/// it was checked against (`ReviewSuggestionValidator`).
public struct SuggestedReviewComment: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// Stable within one suggestion: its position in the agent's list.
    public var id: Int
    public var path: String
    public var side: DiffSide
    public var line: Int
    public var body: String

    public init(id: Int, path: String, anchor: PatchAnchor, body: String) {
        self.id = id
        self.path = path
        side = anchor.side
        line = anchor.line
        self.body = body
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
///
/// `verdict` is nil when the agent had nothing useful to suggest. That is
/// still a valid, cached answer, so the agent isn't asked again for the same
/// commit, but it shows no icon and fills nothing in.
public struct ReviewSuggestion: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var verdict: ReviewVerdict?
    public var confidence: ReviewConfidence
    public var rationale: String
    public var body: String
    public var comments: [SuggestedReviewComment]
    /// Comments the agent wrote whose path or line isn't in the diff. They
    /// are left out rather than shown on the wrong line.
    public var droppedComments: Int

    public init(
        schemaVersion: Int = ReviewSuggestionSchema.version,
        verdict: ReviewVerdict?,
        confidence: ReviewConfidence,
        rationale: String,
        body: String,
        comments: [SuggestedReviewComment] = [],
        droppedComments: Int = 0
    ) {
        self.schemaVersion = schemaVersion
        self.verdict = verdict
        self.confidence = confidence
        self.rationale = rationale
        self.body = body
        self.comments = comments
        self.droppedComments = droppedComments
    }

    /// False when the agent had nothing useful to say.
    public var isUseful: Bool {
        verdict != nil
    }

    /// What an inbox or menu bar row shows, or nil when there's nothing to show.
    public var badge: ReviewSuggestionBadge? {
        verdict.map { ReviewSuggestionBadge(verdict: $0, rationale: rationale) }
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
