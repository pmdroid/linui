import Foundation
import GitHubAPI
import LinUICore

/// The Linear issue a pull request is linked to, as far as the Guide needs it.
public struct GuideLinkedIssue: Equatable, Sendable {
    public var identifier: String
    public var title: String
    /// The issue description in Markdown.
    public var description: String

    public init(identifier: String, title: String, description: String) {
        self.identifier = identifier
        self.title = title
        self.description = description
    }

    public init(_ issue: IssueDetail) {
        self.init(identifier: issue.identifier, title: issue.title, description: issue.descriptionText)
    }
}

/// Everything a Guide is made from: what the Review tab already loaded, the
/// pull request's commits, and the linked Linear issue. It holds no
/// credentials, so none can reach the agent.
public struct GuideInput: Equatable, Sendable {
    /// The parsed diff, with the pull request's title and description in
    /// `metadata`.
    public var diff: PullRequestDiff
    /// Oldest first, from `PullRequestDiffClient.commits`. Empty when they
    /// couldn't be loaded; the Guide is made without them.
    public var commits: [PullRequestCommit]
    public var issue: GuideLinkedIssue?
    /// The reviewer's note from the Agent sessions panel ("regroup tests
    /// separately"), sent last in the prompt. Nil for a plain Guide.
    public var steering: String?

    public init(
        diff: PullRequestDiff,
        commits: [PullRequestCommit] = [],
        issue: GuideLinkedIssue? = nil,
        steering: String? = nil
    ) {
        self.diff = diff
        self.commits = commits
        self.issue = issue
        self.steering = steering
    }

    /// The files the Guide covers: every file of the loaded diff.
    public var files: [PullRequestFileDiff] {
        diff.files
    }
}
