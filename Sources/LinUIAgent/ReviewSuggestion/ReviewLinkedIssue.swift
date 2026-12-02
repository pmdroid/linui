import LinUICore

public struct ReviewLinkedIssue: Equatable, Sendable {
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
