import Foundation

/// Assigns a Linear issue. Only a confirmed triage suggestion ("Assign to
/// me") calls it; nothing in LinUI assigns issues on its own.
public protocol IssueAssigning: Sendable {
    func assign(issueID: String, toUserID userID: String) async throws
}

/// Assignments for the sample workspace: kept in memory, never sent.
public actor SampleIssueAssigner: IssueAssigning {
    /// Issue id → the user it was assigned to.
    public private(set) var assignments: [String: String] = [:]

    public init() {}

    public func assign(issueID: String, toUserID userID: String) async throws {
        assignments[issueID] = userID
    }
}
