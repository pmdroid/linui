import Foundation

/// The kinds of section a Guide has, in the order a reviewer reads them:
/// the core change, the code that supports it, tests, configuration, then
/// generated and other low-signal files.
public enum GuideSectionKind: String, CaseIterable, Codable, Sendable, Comparable {
    case core
    case supporting
    case tests
    case config
    case generated

    /// Position in the reading order above.
    public var rank: Int {
        Self.allCases.firstIndex(of: self) ?? Self.allCases.count
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rank < rhs.rank
    }

    public var title: String {
        switch self {
        case .core: "Core change"
        case .supporting: "Supporting changes"
        case .tests: "Tests"
        case .config: "Configuration"
        case .generated: "Generated and low-signal files"
        }
    }

    /// The collapse state LinUI enforces for this kind, or nil when the
    /// agent decides. Core is always open; tests and low-signal files start
    /// collapsed.
    public var fixedCollapsedByDefault: Bool? {
        switch self {
        case .core: false
        case .tests, .generated: true
        case .supporting, .config: nil
        }
    }
}

/// Lines `start ..< start + count` in one version of a file, as in a hunk
/// header (`@@ -start,count +start,count @@`).
public struct GuideLineRange: Equatable, Hashable, Sendable, Codable {
    public var start: Int
    public var count: Int

    public init(start: Int, count: Int) {
        self.start = start
        self.count = count
    }
}

/// One hunk of a changed file: its `PatchHunk.id` (its position in the
/// file's patch), header and line ranges, copied from the diff the Guide was
/// validated against.
public struct GuideHunkRef: Equatable, Hashable, Sendable, Codable, Identifiable {
    public var id: Int
    public var header: String
    public var oldLines: GuideLineRange
    public var newLines: GuideLineRange

    public init(id: Int, header: String, oldLines: GuideLineRange, newLines: GuideLineRange) {
        self.id = id
        self.header = header
        self.oldLines = oldLines
        self.newLines = newLines
    }
}

/// A changed file in a section. The section owns the whole file; `hunks`
/// are the ones worth reading, in the order to read them. When the agent
/// named none, they are all of the file's hunks. Files without a text diff
/// (binary, renamed without changes, too large) have none.
public struct GuideFileRef: Equatable, Sendable, Codable, Identifiable {
    public var path: String
    public var hunks: [GuideHunkRef]

    public var id: String {
        path
    }

    public init(path: String, hunks: [GuideHunkRef] = []) {
        self.path = path
        self.hunks = hunks
    }
}

/// One group of changes, such as "Vector clocks replace last-writer-wins".
public struct GuideSection: Equatable, Sendable, Codable, Identifiable {
    /// Unique within the Guide; `Guide.readingOrder` lists these.
    public var id: String
    public var kind: GuideSectionKind
    public var title: String
    /// What changed and why, in a few sentences.
    public var explanation: String
    public var collapsedByDefault: Bool
    public var files: [GuideFileRef]

    public init(
        id: String,
        kind: GuideSectionKind,
        title: String,
        explanation: String,
        collapsedByDefault: Bool,
        files: [GuideFileRef]
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.explanation = explanation
        self.collapsedByDefault = collapsedByDefault
        self.files = files
    }
}

/// Where a risk note points: a file, or one hunk of it.
public struct GuideRiskRef: Equatable, Sendable, Codable {
    public var path: String
    public var hunk: GuideHunkRef?

    public init(path: String, hunk: GuideHunkRef? = nil) {
        self.path = path
        self.hunk = hunk
    }
}

/// Something the reviewer should look at closely.
public struct GuideRisk: Equatable, Sendable, Codable {
    public var note: String
    public var refs: [GuideRiskRef]

    public init(note: String, refs: [GuideRiskRef] = []) {
        self.note = note
        self.refs = refs
    }
}

/// A guided review of one pull request: its changed files grouped into
/// ordered sections (core, supporting, tests, config, generated), with an
/// overview, risk notes and a suggested reading order.
///
/// LinUI builds one only through `GuideValidator`, so every Guide covers
/// each changed file of the diff it was made for exactly once, every hunk
/// ref exists in that diff, and sections are sorted by kind.
/// docs/guided-review.md documents the JSON the agent writes.
public struct Guide: Equatable, Sendable, Codable {
    /// `GuideSchema.version` when the Guide was made, for caches.
    public var schemaVersion: Int
    public var overview: String
    public var sections: [GuideSection]
    public var risks: [GuideRisk]
    /// Section ids in the order the agent suggests reading them. Every
    /// section is listed once.
    public var readingOrder: [String]

    public init(
        schemaVersion: Int = GuideSchema.version,
        overview: String,
        sections: [GuideSection],
        risks: [GuideRisk],
        readingOrder: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.overview = overview
        self.sections = sections
        self.risks = risks
        self.readingOrder = readingOrder
    }

    public func section(id: String) -> GuideSection? {
        sections.first { $0.id == id }
    }

    /// The section that owns `path`.
    public func section(containing path: String) -> GuideSection? {
        sections.first { section in section.files.contains { $0.path == path } }
    }

    /// The sections in `readingOrder`.
    public var sectionsInReadingOrder: [GuideSection] {
        readingOrder.compactMap(section(id:))
    }

    /// Every file path, section by section.
    public var paths: [String] {
        sections.flatMap { $0.files.map(\.path) }
    }
}
