import Foundation

public struct IssueAttachment: Equatable, Sendable, Identifiable, Codable {
    /// The subset of Linear's free-form attachment `metadata` that LinUI reads.
    /// Linear's GitHub integration fills these for pull request attachments.
    public struct Metadata: Equatable, Sendable, Codable {
        public var number: Int?
        public var status: String?
        public var draft: Bool?
        public var repository: String?
        public var branch: String?
        public var targetBranch: String?
        public var reviewDecision: String?

        public init(
            number: Int? = nil,
            status: String? = nil,
            draft: Bool? = nil,
            repository: String? = nil,
            branch: String? = nil,
            targetBranch: String? = nil,
            reviewDecision: String? = nil
        ) {
            self.number = number
            self.status = status
            self.draft = draft
            self.repository = repository
            self.branch = branch
            self.targetBranch = targetBranch
            self.reviewDecision = reviewDecision
        }
    }

    public var id: String
    public var title: String
    public var subtitle: String?
    public var url: URL
    public var sourceType: String?
    public var createdAt: Date?
    public var metadata: Metadata

    public init(
        id: String,
        title: String,
        subtitle: String?,
        url: URL,
        sourceType: String?,
        createdAt: Date? = nil,
        metadata: Metadata = Metadata()
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.url = url
        self.sourceType = sourceType
        self.createdAt = createdAt
        self.metadata = metadata
    }

    /// Set when this attachment is a GitHub pull request.
    public var pullRequest: LinkedPullRequest? {
        LinkedPullRequest(attachment: self)
    }
}

/// A GitHub pull request linked to an issue through an attachment.
///
/// Detection follows Linear's GitHub integration: the attachment's
/// `sourceType` is `github`, and either the metadata carries a PR number or
/// the URL has the `/owner/repo/pull/N` shape.
public struct LinkedPullRequest: Equatable, Sendable, Identifiable {
    public enum Status: String, Equatable, Sendable {
        case open
        case draft
        case merged
        case closed
        case unknown

        public var label: String {
            switch self {
            case .open: "Open"
            case .draft: "Draft"
            case .merged: "Merged"
            case .closed: "Closed"
            case .unknown: "Linked"
            }
        }
    }

    public static let githubSourceType = "github"

    public var attachmentID: String
    public var url: URL
    public var title: String
    public var number: Int
    public var repository: String?
    public var status: Status
    public var branch: String?
    public var targetBranch: String?
    public var reviewDecision: String?

    public var id: String {
        attachmentID
    }

    public init?(attachment: IssueAttachment) {
        guard attachment.sourceType?.lowercased() == Self.githubSourceType else {
            return nil
        }
        let path = Self.pullPath(of: attachment.url)
        guard let number = attachment.metadata.number ?? path?.number else {
            return nil
        }
        attachmentID = attachment.id
        url = attachment.url
        title = attachment.title
        self.number = number
        repository = attachment.metadata.repository ?? path?.repository
        status = Self.status(from: attachment.metadata)
        branch = attachment.metadata.branch
        targetBranch = attachment.metadata.targetBranch
        reviewDecision = attachment.metadata.reviewDecision
    }

    /// `owner/repo#123`, or `#123` when the repository is unknown.
    public var reference: String {
        if let repository, !repository.isEmpty {
            return "\(repository)#\(number)"
        }
        return "#\(number)"
    }

    public var reviewDecisionLabel: String? {
        switch reviewDecision?.uppercased() {
        case "APPROVED": "Approved"
        case "CHANGES_REQUESTED": "Changes requested"
        case "REVIEW_REQUIRED": "Review required"
        default: nil
        }
    }

    private static func status(from metadata: IssueAttachment.Metadata) -> Status {
        let raw = metadata.status?.lowercased()
        if raw == "merged" {
            return .merged
        }
        if raw == "closed" {
            return .closed
        }
        if metadata.draft == true || raw == "draft" {
            return .draft
        }
        if let raw, !raw.isEmpty {
            return .open
        }
        return .unknown
    }

    private static func pullPath(of url: URL) -> (repository: String, number: Int)? {
        guard let host = url.host?.lowercased(), host == "github.com" || host == "www.github.com" else {
            return nil
        }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 4, parts[2] == "pull", let number = Int(parts[3]), number > 0 else {
            return nil
        }
        return ("\(parts[0])/\(parts[1])", number)
    }
}
