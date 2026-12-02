import Foundation

/// One GraphQL operation, encoded as the JSON body Linear expects.
public struct LinearGraphQLOperation: Equatable, Sendable, Encodable {
    public var operationName: String
    public var query: String
    public var variables: [String: String]

    public init(operationName: String, query: String, variables: [String: String]) {
        self.operationName = operationName
        self.query = query
        self.variables = variables
    }
}

/// GraphQL documents for the issue detail pane.
///
/// `IssueDetail` loads everything in one request: fields, the first 100
/// comments, relations both ways, and attachments. Linear rejects a single
/// query whose complexity estimate exceeds 10,000, and a connection multiplies
/// its children by its page size. Comments therefore come back as one flat page
/// with `parentId` (threads are rebuilt client-side) instead of nesting a
/// `children` connection, which would multiply by 100 twice. Issues with more
/// than 100 comments fetch the rest with `IssueComments`, 100 at a time.
public enum IssueDetailQuery {
    public static let commentPageSize = 100

    public static func issue(id: String) -> LinearGraphQLOperation {
        LinearGraphQLOperation(operationName: "IssueDetail", query: issueDocument, variables: ["id": id])
    }

    public static func comments(issueID: String, after cursor: String) -> LinearGraphQLOperation {
        LinearGraphQLOperation(
            operationName: "IssueComments",
            query: commentsDocument,
            variables: ["id": issueID, "after": cursor]
        )
    }

    static let personFields = "id displayName avatarUrl"

    static let relatedIssueFields = "id identifier title url state { name type color }"

    static let commentConnectionFields = """
    pageInfo { hasNextPage endCursor }
        nodes {
          id body createdAt editedAt url parentId resolvedAt
          agentSession { id }
          parent { agentSession { id } id }
          user { \(personFields) }
          botActor { id name avatarUrl }
          externalUser { \(personFields) }
          resolvingUser { \(personFields) }
        }
    """

    public static let issueDocument = """
    query IssueDetail($id: String!) {
      issue(id: $id) {
        id identifier title url description priority priorityLabel dueDate branchName updatedAt
        state { name type color }
        assignee { \(personFields) }
        delegate { id name displayName avatarUrl }
        labels(first: 50) { nodes { name color } }
        project { id name }
        cycle { id number name startsAt endsAt }
        team { key }
        comments(first: \(commentPageSize), orderBy: createdAt) {
          \(commentConnectionFields)
        }
        relations(first: 50) { nodes { id type relatedIssue { \(relatedIssueFields) } } }
        inverseRelations(first: 50) { nodes { id type issue { \(relatedIssueFields) } } }
        attachments(first: 50) { nodes { id title subtitle url sourceType metadata createdAt } }
      }
    }
    """

    public static let commentsDocument = """
    query IssueComments($id: String!, $after: String!) {
      issue(id: $id) {
        id
        comments(first: \(commentPageSize), after: $after, orderBy: createdAt) {
          \(commentConnectionFields)
        }
      }
    }
    """
}
