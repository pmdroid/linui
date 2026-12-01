import Foundation

/// One reason an agent's reply isn't a valid Guide. `message` is a sentence
/// the correction prompt sends back to the agent.
public enum GuideProblem: Equatable, Hashable, Sendable {
    /// The reply isn't a JSON object.
    case notAnObject
    /// A required field is missing or empty. `field` is a JSON path such as
    /// `sections[1].title`.
    case missingField(String)
    /// A field has the wrong type.
    case wrongType(field: String, expected: String)
    case unknownKind(field: String, value: String)
    case duplicateSectionID(String)
    /// A path that isn't a changed file of the diff.
    case unknownFile(field: String, path: String)
    /// A hunk id the file doesn't have.
    case unknownHunk(field: String, path: String, hunk: Int)
    /// A file in more than one section.
    case fileInSeveralSections(path: String, sections: [String])
    /// A changed file no section has.
    case missingFile(String)
    /// A file LinUI classifies (lockfile, test, …) in a section of another kind.
    case misplacedFile(path: String, required: GuideSectionKind, actual: GuideSectionKind)
    case unknownSectionInReadingOrder(String)
    case repeatedSectionInReadingOrder(String)

    public var message: String {
        switch self {
        case .notAnObject:
            "The reply must be one JSON object."
        case let .missingField(field):
            "\(field) is missing or empty."
        case let .wrongType(field, expected):
            "\(field) must be \(expected)."
        case let .unknownKind(field, value):
            "\(field) is \"\(value)\"; use one of "
                + GuideSectionKind.allCases.map(\.rawValue).joined(separator: ", ") + "."
        case let .duplicateSectionID(id):
            "Section id \"\(id)\" is used more than once."
        case let .unknownFile(field, path):
            "\(field) names \(path), which is not a changed file of this pull request."
        case let .unknownHunk(field, path, hunk):
            "\(field) names hunk \(hunk) of \(path), which has no such hunk."
        case let .fileInSeveralSections(path, sections):
            "\(path) is in several sections (\(sections.joined(separator: ", "))); put it in exactly one."
        case let .missingFile(path):
            "\(path) is in no section; every changed file must be in exactly one."
        case let .misplacedFile(path, required, actual):
            "\(path) is in a \(actual.rawValue) section but must be in a \(required.rawValue) section."
        case let .unknownSectionInReadingOrder(id):
            "readingOrder names \"\(id)\", which is not a section id."
        case let .repeatedSectionInReadingOrder(id):
            "readingOrder lists \"\(id)\" more than once."
        }
    }
}

/// Why a reply was rejected: every problem found, not only the first.
public struct GuideValidationError: Error, Equatable, Sendable {
    public var problems: [GuideProblem]

    public init(problems: [GuideProblem]) {
        self.problems = problems
    }
}

extension GuideValidationError: LocalizedError {
    public var errorDescription: String? {
        let first = problems.first?.message ?? "The reply was empty."
        let more = problems.count > 1 ? " (\(problems.count - 1) more problems)" : ""
        return "The agent's guide didn't match this pull request: \(first)\(more)"
    }
}
