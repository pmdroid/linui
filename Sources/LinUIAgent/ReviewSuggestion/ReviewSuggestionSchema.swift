import Foundation

/// The JSON Schema LinUI sends with every review suggestion prompt
/// (`AgentPrompt.outputSchema`). docs/review-suggestions.md explains it.
public enum ReviewSuggestionSchema {
    /// Bump when the JSON shape changes; cached suggestions of another
    /// version are made again.
    public static let version = 2

    public static let maxRationaleLength = 200
    public static let maxBodyLength = 2000
    public static let maxCommentLength = 1000
    public static let maxSummaryLength = 120
    public static let maxComments = 10

    public static let outputSchema: JSONValue = [
        "type": "object",
        "additionalProperties": false,
        "required": ["confidence", "rationale", "body", "comments"],
        "properties": [
            "confidence": ["enum": .array(ReviewConfidence.allCases.map { .string($0.rawValue) })],
            "rationale": [
                "type": "string",
                "maxLength": .number(Double(maxRationaleLength)),
                "description": "One line explaining the main finding or why the change looks good.",
            ],
            "body": [
                "type": "string",
                "maxLength": .number(Double(maxBodyLength)),
                "description": "The review summary, in the reviewer's voice.",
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
        "required": ["path", "body", "severity"],
        "properties": [
            "severity": ["enum": .array(ReviewCommentSeverity.outputValues.map(JSONValue.string))],
            "summary": [
                "type": "string",
                "maxLength": .number(Double(maxSummaryLength)),
                "description": "A one-line summary of the finding.",
            ],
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
