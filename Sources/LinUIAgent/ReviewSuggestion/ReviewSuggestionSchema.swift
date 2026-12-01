import Foundation

/// The JSON Schema LinUI sends with every review suggestion prompt
/// (`AgentPrompt.outputSchema`). docs/review-suggestions.md explains it.
///
/// Reply shape:
///
///     {
///       "verdict": "approve",
///       "confidence": "high",
///       "rationale": "Clean swap to clock ordering; tests cover the equal-clock path.",
///       "body": "Looks right. Equal clocks go through .concurrent and merge. Approving.",
///       "comments": [
///         {"path": "Sources/Sync/ConflictResolver.swift", "line": 46, "side": "RIGHT", "body": "…"}
///       ]
///     }
///
/// `verdict` `none` means the agent has nothing useful to suggest.
/// `ReviewSuggestionValidator` checks the rest against the diff.
public enum ReviewSuggestionSchema {
    /// Bump when the JSON shape changes; cached suggestions of another
    /// version are made again.
    public static let version = 1

    public static let maxRationaleLength = 200
    public static let maxBodyLength = 2000
    public static let maxCommentLength = 1000
    public static let maxComments = 10

    /// The verdict values, including `none`.
    public static let verdicts: [String] = ReviewVerdict.allCases.map(\.rawValue) + [noVerdict]
    public static let noVerdict = "none"

    public static let outputSchema: JSONValue = [
        "type": "object",
        "additionalProperties": false,
        "required": ["verdict", "confidence", "rationale", "body", "comments"],
        "properties": [
            "verdict": [
                "enum": .array(verdicts.map(JSONValue.string)),
                "description": "approve, comment, or request_changes; none when you have nothing useful to suggest.",
            ],
            "confidence": ["enum": .array(ReviewConfidence.allCases.map { .string($0.rawValue) })],
            "rationale": [
                "type": "string",
                "maxLength": .number(Double(maxRationaleLength)),
                "description": "One line: why this verdict.",
            ],
            "body": [
                "type": "string",
                "maxLength": .number(Double(maxBodyLength)),
                "description": "The review summary, in the reviewer's voice. Empty for none.",
            ],
            "comments": [
                "type": "array",
                "maxItems": .number(Double(maxComments)),
                "items": commentSchema,
                "description": "Inline comments on changed lines. Empty when there are none.",
            ],
        ],
    ]

    private static let commentSchema: JSONValue = [
        "type": "object",
        "additionalProperties": false,
        "required": ["path", "body"],
        "properties": [
            "path": ["type": "string", "description": "The file's path exactly as listed in the context."],
            "line": [
                "type": "integer",
                "minimum": 1,
                "description": "The line number shown in the numbered patch (R12 means line 12, side RIGHT).",
            ],
            "side": [
                "enum": ["RIGHT", "LEFT"],
                "description": "RIGHT for R lines (the new version), LEFT for L lines (removed). Default RIGHT.",
            ],
            "hunk": [
                "type": "integer",
                "minimum": 0,
                "description": "Instead of line: the hunk id; the comment goes on its first changed line.",
            ],
            "body": ["type": "string", "maxLength": .number(Double(maxCommentLength))],
        ],
    ]
}
