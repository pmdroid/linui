import Foundation

/// The JSON Schema LinUI sends with every Guide prompt
/// (`AgentPrompt.outputSchema`). docs/guided-review.md explains each field.
///
/// Reply shape:
///
///     {
///       "overview": "…",
///       "sections": [{
///         "id": "vector-clocks", "kind": "core", "title": "…", "explanation": "…",
///         "collapsedByDefault": false,
///         "files": [{"path": "Sources/Sync/VectorClock.swift", "hunks": [0]}]
///       }],
///       "risks": [{"note": "…", "refs": [{"path": "…", "hunk": 1}]}],
///       "readingOrder": ["vector-clocks"]
///     }
///
/// The schema only describes the shape. `GuideValidator` checks the rest
/// against the diff: paths and hunk ids that exist, every file in exactly
/// one section, low-signal files and tests in their sections.
public enum GuideSchema {
    /// Bump when the JSON shape changes; cached Guides of another version
    /// are made again.
    public static let version = 1

    public static let maxOverviewLength = 1200
    public static let maxTitleLength = 120
    public static let maxExplanationLength = 1500
    public static let maxRiskLength = 600
    public static let maxRisks = 8
    public static let maxSectionIDLength = 64

    public static let outputSchema: JSONValue = [
        "type": "object",
        "additionalProperties": false,
        "required": ["overview", "sections", "risks", "readingOrder"],
        "properties": [
            "overview": [
                "type": "string",
                "maxLength": .number(Double(maxOverviewLength)),
                "description": "Two to four sentences: what the pull request does and why.",
            ],
            "sections": [
                "type": "array",
                "minItems": 1,
                "items": sectionSchema,
                "description": "Groups of related changes, core first, then supporting, tests, config, generated.",
            ],
            "risks": [
                "type": "array",
                "maxItems": .number(Double(maxRisks)),
                "items": riskSchema,
                "description": "Places that deserve a careful look. Empty when there are none.",
            ],
            "readingOrder": [
                "type": "array",
                "items": ["type": "string"],
                "description": "Every section id once, in the order a reviewer should read them.",
            ],
        ],
    ]

    private static let sectionSchema: JSONValue = [
        "type": "object",
        "additionalProperties": false,
        "required": ["id", "kind", "title", "explanation", "collapsedByDefault", "files"],
        "properties": [
            "id": [
                "type": "string",
                "pattern": "^[a-z0-9][a-z0-9-]*$",
                "maxLength": .number(Double(maxSectionIDLength)),
                "description": "A short unique slug, such as vector-clocks.",
            ],
            "kind": ["enum": .array(GuideSectionKind.allCases.map { .string($0.rawValue) })],
            "title": ["type": "string", "maxLength": .number(Double(maxTitleLength))],
            "explanation": [
                "type": "string",
                "maxLength": .number(Double(maxExplanationLength)),
                "description": "What changed in this group and why, in one to four sentences.",
            ],
            "collapsedByDefault": [
                "type": "boolean",
                "description": "false for core; true for tests and generated; your call for supporting and config.",
            ],
            "files": [
                "type": "array",
                "minItems": 1,
                "items": fileSchema,
            ],
        ],
    ]

    private static let fileSchema: JSONValue = [
        "type": "object",
        "additionalProperties": false,
        "required": ["path"],
        "properties": [
            "path": ["type": "string", "description": "The file's path exactly as listed in the context."],
            "hunks": [
                "type": "array",
                "items": ["type": "integer", "minimum": 0],
                "description": "Ids of the file's hunks worth reading, in reading order. Omit for all of them.",
            ],
        ],
    ]

    private static let riskSchema: JSONValue = [
        "type": "object",
        "additionalProperties": false,
        "required": ["note"],
        "properties": [
            "note": ["type": "string", "maxLength": .number(Double(maxRiskLength))],
            "refs": [
                "type": "array",
                "items": [
                    "type": "object",
                    "additionalProperties": false,
                    "required": ["path"],
                    "properties": [
                        "path": ["type": "string"],
                        "hunk": ["type": "integer", "minimum": 0],
                    ],
                ],
            ],
        ],
    ]
}
