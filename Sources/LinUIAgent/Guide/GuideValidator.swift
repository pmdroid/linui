import Foundation
import GitHubAPI

/// The changed files and hunks a Guide may reference: the loaded diff.
public struct GuideDiffIndex: Equatable, Sendable {
    /// Every changed file's path, in diff order.
    public let paths: [String]
    private let hunks: [String: [GuideHunkRef]]

    public init(files: [PullRequestFileDiff]) {
        paths = files.map(\.file.filename)
        var hunks: [String: [GuideHunkRef]] = [:]
        for file in files {
            hunks[file.file.filename] = file.content.hunks.map { hunk in
                GuideHunkRef(
                    id: hunk.id,
                    header: hunk.header,
                    oldLines: GuideLineRange(start: hunk.oldStart, count: hunk.oldCount),
                    newLines: GuideLineRange(start: hunk.newStart, count: hunk.newCount)
                )
            }
        }
        self.hunks = hunks
    }

    public func contains(_ path: String) -> Bool {
        hunks[path] != nil
    }

    /// The file's hunks in patch order; empty for files without a text diff.
    public func hunks(of path: String) -> [GuideHunkRef] {
        hunks[path] ?? []
    }

    public func hunk(_ id: Int, of path: String) -> GuideHunkRef? {
        hunks[path]?.first { $0.id == id }
    }
}

/// Turns the agent's JSON into a `Guide`, or rejects it. Nothing partial
/// comes out: any problem fails the whole reply.
///
/// Beyond the JSON Schema it checks the reply against the diff: every path
/// and hunk id exists, every changed file is in exactly one section, files
/// `GuideFileClassifier` places (lockfiles, snapshots, generated code,
/// tests) are in a section of that kind, and `readingOrder` names real
/// sections once each.
///
/// It also normalizes what it accepts: text is trimmed and clipped to the
/// schema's limits, sections are sorted by kind (core first, generated last,
/// keeping the agent's order within a kind), `collapsedByDefault` is forced
/// to `GuideSectionKind.fixedCollapsedByDefault` where LinUI fixes it, and
/// sections missing from `readingOrder` are added at its end.
public enum GuideValidator {
    public static func validate(
        _ value: JSONValue,
        files: [PullRequestFileDiff]
    ) throws(GuideValidationError) -> Guide {
        try validate(value, index: GuideDiffIndex(files: files))
    }

    public static func validate(
        _ value: JSONValue,
        index: GuideDiffIndex
    ) throws(GuideValidationError) -> Guide {
        var reader = GuideReader(index: index)
        let guide = reader.read(value)
        guard reader.problems.isEmpty, let guide else {
            throw GuideValidationError(problems: reader.problems.isEmpty ? [.notAnObject] : reader.problems)
        }
        return guide
    }
}

private struct GuideReader {
    let index: GuideDiffIndex
    var problems: [GuideProblem] = []

    mutating func read(_ value: JSONValue) -> Guide? {
        guard case let .object(root) = value else {
            problems.append(.notAnObject)
            return nil
        }
        let overview = text(root["overview"], field: "overview", limit: GuideSchema.maxOverviewLength)
        var sections: [GuideSection] = []
        if let raw = array(root["sections"], field: "sections") {
            if raw.isEmpty {
                problems.append(.missingField("sections"))
            }
            for (offset, entry) in raw.enumerated() {
                if let section = section(entry, field: "sections[\(offset)]") {
                    sections.append(section)
                }
            }
        }
        checkSectionIDs(sections)
        checkFiles(sections)
        let risks = risks(root["risks"])
        let readingOrder = readingOrder(root["readingOrder"], sections: sections)
        guard problems.isEmpty, let overview else {
            return nil
        }
        let sorted = sections.enumerated()
            .sorted { ($0.element.kind.rank, $0.offset) < ($1.element.kind.rank, $1.offset) }
            .map(\.element)
        return Guide(overview: overview, sections: sorted, risks: risks, readingOrder: readingOrder)
    }

    // MARK: Sections

    private mutating func section(_ value: JSONValue, field: String) -> GuideSection? {
        guard case let .object(fields) = value else {
            problems.append(.wrongType(field: field, expected: "an object"))
            return nil
        }
        let id = text(fields["id"], field: "\(field).id", limit: GuideSchema.maxSectionIDLength)
        let kind = kind(fields["kind"], field: "\(field).kind")
        let title = text(fields["title"], field: "\(field).title", limit: GuideSchema.maxTitleLength)
        let explanation = text(
            fields["explanation"],
            field: "\(field).explanation",
            limit: GuideSchema.maxExplanationLength
        )
        let collapsed = bool(fields["collapsedByDefault"], field: "\(field).collapsedByDefault")
        var files: [GuideFileRef] = []
        if let raw = array(fields["files"], field: "\(field).files") {
            if raw.isEmpty {
                problems.append(.missingField("\(field).files"))
            }
            for (offset, entry) in raw.enumerated() {
                if let file = fileRef(entry, field: "\(field).files[\(offset)]") {
                    files.append(file)
                }
            }
        }
        guard let id, let kind, let title, let explanation, let collapsed else {
            return nil
        }
        return GuideSection(
            id: id,
            kind: kind,
            title: title,
            explanation: explanation,
            collapsedByDefault: kind.fixedCollapsedByDefault ?? collapsed,
            files: files
        )
    }

    private mutating func kind(_ value: JSONValue?, field: String) -> GuideSectionKind? {
        guard let raw = string(value, field: field) else {
            return nil
        }
        guard let kind = GuideSectionKind(rawValue: raw.trimmingCharacters(in: .whitespaces).lowercased())
        else {
            problems.append(.unknownKind(field: field, value: raw))
            return nil
        }
        return kind
    }

    private mutating func fileRef(_ value: JSONValue, field: String) -> GuideFileRef? {
        guard case let .object(fields) = value else {
            problems.append(.wrongType(field: field, expected: "an object"))
            return nil
        }
        guard let path = string(fields["path"], field: "\(field).path") else {
            return nil
        }
        guard index.contains(path) else {
            problems.append(.unknownFile(field: "\(field).path", path: path))
            return nil
        }
        guard let rawHunks = fields["hunks"], rawHunks != .null else {
            return GuideFileRef(path: path, hunks: index.hunks(of: path))
        }
        guard let entries = array(rawHunks, field: "\(field).hunks") else {
            return nil
        }
        var hunks: [GuideHunkRef] = []
        for (offset, entry) in entries.enumerated() {
            guard let id = int(entry, field: "\(field).hunks[\(offset)]") else {
                continue
            }
            guard let hunk = index.hunk(id, of: path) else {
                problems.append(.unknownHunk(field: "\(field).hunks[\(offset)]", path: path, hunk: id))
                continue
            }
            if !hunks.contains(hunk) {
                hunks.append(hunk)
            }
        }
        return GuideFileRef(path: path, hunks: hunks.isEmpty ? index.hunks(of: path) : hunks)
    }

    private mutating func checkSectionIDs(_ sections: [GuideSection]) {
        var seen: Set<String> = []
        for section in sections where !seen.insert(section.id).inserted {
            problems.append(.duplicateSectionID(section.id))
        }
    }

    /// Every changed file in exactly one section, of the kind LinUI requires.
    private mutating func checkFiles(_ sections: [GuideSection]) {
        var owners: [String: [GuideSection]] = [:]
        for section in sections {
            for file in section.files {
                owners[file.path, default: []].append(section)
            }
        }
        for path in index.paths {
            guard let found = owners[path] else {
                problems.append(.missingFile(path))
                continue
            }
            guard found.count == 1 else {
                problems.append(.fileInSeveralSections(path: path, sections: found.map(\.id)))
                continue
            }
            if let required = GuideFileClassifier.classify(path).requiredKind, found[0].kind != required {
                problems.append(.misplacedFile(path: path, required: required, actual: found[0].kind))
            }
        }
    }

    // MARK: Risks and reading order

    private mutating func risks(_ value: JSONValue?) -> [GuideRisk] {
        guard let entries = array(value, field: "risks") else {
            return []
        }
        var risks: [GuideRisk] = []
        for (offset, entry) in entries.prefix(GuideSchema.maxRisks).enumerated() {
            let field = "risks[\(offset)]"
            guard case let .object(fields) = entry else {
                problems.append(.wrongType(field: field, expected: "an object"))
                continue
            }
            let note = text(fields["note"], field: "\(field).note", limit: GuideSchema.maxRiskLength)
            var refs: [GuideRiskRef] = []
            if let rawRefs = fields["refs"], rawRefs != .null, let entries = array(
                rawRefs,
                field: "\(field).refs"
            ) {
                for (refOffset, rawRef) in entries.enumerated() {
                    if let ref = riskRef(rawRef, field: "\(field).refs[\(refOffset)]") {
                        refs.append(ref)
                    }
                }
            }
            if let note {
                risks.append(GuideRisk(note: note, refs: refs))
            }
        }
        return risks
    }

    private mutating func riskRef(_ value: JSONValue, field: String) -> GuideRiskRef? {
        guard case let .object(fields) = value else {
            problems.append(.wrongType(field: field, expected: "an object"))
            return nil
        }
        guard let path = string(fields["path"], field: "\(field).path") else {
            return nil
        }
        guard index.contains(path) else {
            problems.append(.unknownFile(field: "\(field).path", path: path))
            return nil
        }
        guard let rawHunk = fields["hunk"], rawHunk != .null else {
            return GuideRiskRef(path: path)
        }
        guard let id = int(rawHunk, field: "\(field).hunk") else {
            return nil
        }
        guard let hunk = index.hunk(id, of: path) else {
            problems.append(.unknownHunk(field: "\(field).hunk", path: path, hunk: id))
            return nil
        }
        return GuideRiskRef(path: path, hunk: hunk)
    }

    private mutating func readingOrder(_ value: JSONValue?, sections: [GuideSection]) -> [String] {
        let ids = Set(sections.map(\.id))
        var order: [String] = []
        for (offset, entry) in (array(value, field: "readingOrder") ?? []).enumerated() {
            guard let id = string(entry, field: "readingOrder[\(offset)]") else {
                continue
            }
            if !ids.contains(id) {
                problems.append(.unknownSectionInReadingOrder(id))
            } else if order.contains(id) {
                problems.append(.repeatedSectionInReadingOrder(id))
            } else {
                order.append(id)
            }
        }
        let missing = sections.sorted { $0.kind < $1.kind }.map(\.id).filter { !order.contains($0) }
        return order + missing
    }

    // MARK: Values

    private mutating func text(_ value: JSONValue?, field: String, limit: Int) -> String? {
        guard let raw = string(value, field: field) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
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

    private mutating func bool(_ value: JSONValue?, field: String) -> Bool? {
        guard let value, value != .null else {
            problems.append(.missingField(field))
            return nil
        }
        guard let bool = value.boolValue else {
            problems.append(.wrongType(field: field, expected: "true or false"))
            return nil
        }
        return bool
    }

    private mutating func int(_ value: JSONValue, field: String) -> Int? {
        guard let int = value.intValue, int >= 0 else {
            problems.append(.wrongType(field: field, expected: "a hunk id (a whole number from 0)"))
            return nil
        }
        return int
    }
}
