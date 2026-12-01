import Foundation
import GitHubAPI

/// One prompt's share of a pull request split into parts.
public struct GuidePart: Equatable, Sendable {
    /// From 1.
    public var number: Int
    public var count: Int
    /// Changed files in the whole pull request.
    public var totalFiles: Int

    public init(number: Int, count: Int, totalFiles: Int) {
        self.number = number
        self.count = count
        self.totalFiles = totalFiles
    }
}

/// How a pull request is split into prompts. A pull request within one
/// part's limits goes as one prompt, as before. A larger one is split into
/// parts of at most `maxFilesPerPart` files and about `partBudget`
/// characters of file context each, so no prompt carries a 3,000-file diff.
///
/// Files are grouped before splitting: source and config first, then tests,
/// then lockfiles, snapshots and generated files, each in diff (path) order.
/// The first part then holds the code the pull request is about, and files
/// of one folder stay together.
public struct GuideChunking: Equatable, Sendable {
    public var maxFilesPerPart: Int
    /// Estimated characters of file context (fields, hunk headers and
    /// patches as `GuidePrompt` sends them) per part.
    public var partBudget: Int

    public init(maxFilesPerPart: Int, partBudget: Int) {
        self.maxFilesPerPart = max(1, maxFilesPerPart)
        self.partBudget = max(1, partBudget)
    }

    public static let standard = GuideChunking(maxFilesPerPart: 120, partBudget: GuidePrompt.totalPatchBudget)

    /// `files` split into parts; one part holding `files` unchanged when
    /// they fit. Every file is in exactly one part.
    public func parts(_ files: [PullRequestFileDiff]) -> [[PullRequestFileDiff]] {
        let costs = files.map(Self.cost)
        if files.count <= maxFilesPerPart, costs.reduce(0, +) <= partBudget {
            return files.isEmpty ? [] : [files]
        }
        let ordered = files.indices.sorted { lhs, rhs in
            let left = Self.rank(files[lhs])
            let right = Self.rank(files[rhs])
            return left == right ? lhs < rhs : left < right
        }
        var parts: [[PullRequestFileDiff]] = []
        var current: [PullRequestFileDiff] = []
        var used = 0
        for index in ordered {
            let cost = costs[index]
            if !current.isEmpty, current.count >= maxFilesPerPart || used + cost > partBudget {
                parts.append(current)
                current = []
                used = 0
            }
            current.append(files[index])
            used += cost
        }
        if !current.isEmpty {
            parts.append(current)
        }
        return parts
    }

    /// About what `GuidePrompt` sends for `file`: its JSON fields and hunk
    /// headers, and its patch up to `GuidePrompt.filePatchLimit` unless the
    /// file is low-signal.
    static func cost(_ file: PullRequestFileDiff) -> Int {
        let fields = 160 + 2 * file.file.filename.count
            + file.content.hunks.reduce(0) { $0 + $1.header.count + 24 }
        guard let patch = file.file.patch, !file.content.hunks.isEmpty,
              GuideFileClassifier.classify(file.file.filename) != .lowSignal
        else {
            return fields
        }
        return fields + min(patch.count, GuidePrompt.filePatchLimit)
    }

    private static func rank(_ file: PullRequestFileDiff) -> Int {
        switch GuideFileClassifier.classify(file.file.filename) {
        case .unclassified, .config: 0
        case .test: 1
        case .lowSignal: 2
        }
    }
}

/// Merges the Guides of a split pull request's parts into one Guide that
/// keeps the Guide rules: every file in exactly one section (the parts
/// cover disjoint files, and each was validated against its own), sections
/// sorted core, supporting, tests, config, generated, and unique section ids.
///
/// Sections of the same kind and title from different parts become one, so
/// "Lockfile updates" isn't repeated per part. The overview is the first
/// part's (each part is asked to describe the whole pull request, and the
/// first holds its main code). Risks are taken from the parts in turn, up
/// to `GuideSchema.maxRisks`.
public enum GuideMerger {
    public static func merge(_ parts: [Guide]) -> Guide {
        guard parts.count > 1, let first = parts.first else {
            return parts.first ?? Guide(overview: "", sections: [], risks: [], readingOrder: [])
        }
        var sections: [GuideSection] = []
        var byTitle: [String: Int] = [:]
        var ids: Set<String> = []
        for (offset, part) in parts.enumerated() {
            for section in part.sections {
                let key = "\(section.kind.rawValue)|\(normalized(section.title))"
                if let index = byTitle[key] {
                    sections[index].files += section.files
                    continue
                }
                var merged = section
                merged.id = uniqueID(section.id, part: offset + 1, taken: ids)
                ids.insert(merged.id)
                byTitle[key] = sections.count
                sections.append(merged)
            }
        }
        let sorted = sections.enumerated()
            .sorted { ($0.element.kind.rank, $0.offset) < ($1.element.kind.rank, $1.offset) }
            .map(\.element)
        return Guide(
            overview: first.overview,
            sections: sorted,
            risks: risks(parts),
            readingOrder: sorted.map(\.id)
        )
    }

    /// What breaks the Guide rules for `index`: files missing, in several
    /// sections or in the wrong kind. Empty for a good merge.
    public static func coverageProblems(of guide: Guide, index: GuideDiffIndex) -> [GuideProblem] {
        var owners: [String: [GuideSection]] = [:]
        for section in guide.sections {
            for file in section.files {
                owners[file.path, default: []].append(section)
            }
        }
        var problems: [GuideProblem] = []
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
        for path in owners.keys.sorted() where !index.contains(path) {
            problems.append(.unknownFile(field: "sections", path: path))
        }
        return problems
    }

    private static func risks(_ parts: [Guide]) -> [GuideRisk] {
        var risks: [GuideRisk] = []
        let longest = parts.map(\.risks.count).max() ?? 0
        for round in 0 ..< longest {
            for part in parts where round < part.risks.count && risks.count < GuideSchema.maxRisks {
                risks.append(part.risks[round])
            }
        }
        return risks
    }

    private static func normalized(_ title: String) -> String {
        title.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    /// `id`, or `id-<part>` (then `-2`, `-3`…) when another part used it,
    /// within `GuideSchema.maxSectionIDLength`.
    private static func uniqueID(_ id: String, part: Int, taken: Set<String>) -> String {
        guard taken.contains(id) else {
            return id
        }
        var counter = 1
        while true {
            let suffix = counter == 1 ? "-\(part)" : "-\(part)-\(counter)"
            let candidate = String(id.prefix(GuideSchema.maxSectionIDLength - suffix.count)) + suffix
            if !taken.contains(candidate) {
                return candidate
            }
            counter += 1
        }
    }
}
