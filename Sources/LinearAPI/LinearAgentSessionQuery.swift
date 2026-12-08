import Foundation

/// GraphQL documents for the Agent sessions panel's Linear agents tab.
///
/// Linear's public schema has `agentSessions` (pagination only, no filter),
/// `agentSession(id:)` and `AgentSession.activities`; `Issue` has no
/// `agentSessions` field. So the panel reads the workspace's newest sessions
/// and filters them on the client.
///
/// Each connection is asked for twice in one request, from the front
/// (`first`) and from the back (`last`). Whichever way Linear orders a
/// connection by default, one of the two pages holds the newest rows; the
/// decoder merges them and keeps the newest. Linear documents no default
/// direction, and finear orders oldest first.
public enum LinearAgentSessionQuery {
    /// Sessions per end of the list.
    public static let sessionPageSize = 50
    /// Activities per end of a session's timeline.
    public static let activityPageSize = 80

    /// The fields the list and the detail share.
    static let sessionFields = """
    id
          status
          url
          summary
          plan
          createdAt
          updatedAt
          startedAt
          endedAt
          dismissedAt
          appUser { id name displayName avatarUrl }
          creator { id name displayName avatarUrl }
          issue { id identifier title url project { id name color } }
          comment { id parent { id } }
          externalLinks { label url }
    """

    static let activityFields = """
    id
            createdAt
            ephemeral
            signal
            sourceComment { id }
            user { id name displayName avatarUrl }
            content {
              __typename
              ... on AgentActivityThoughtContent { body }
              ... on AgentActivityActionContent { action parameter result }
              ... on AgentActivityResponseContent { body }
              ... on AgentActivityErrorContent { body }
              ... on AgentActivityElicitationContent { body }
              ... on AgentActivityPromptContent { body }
            }
    """

    public static let sessionsDocument = listDocument(fields: sessionFields)

    private static let overviewFields = """
    \(sessionFields)
    activityHead: activities(first: 1, orderBy: createdAt) { nodes { \(activityFields) } }
    activityTail: activities(last: 1, orderBy: createdAt) { nodes { \(activityFields) } }
    """

    private static func listDocument(fields: String) -> String {
        """
        query LinUIAgentSessions {
          head: agentSessions(first: \(sessionPageSize), orderBy: updatedAt) {
            pageInfo { startCursor endCursor hasNextPage hasPreviousPage }
            nodes {
              \(fields)
            }
          }
          tail: agentSessions(last: \(sessionPageSize), orderBy: updatedAt) {
            pageInfo { startCursor endCursor hasNextPage hasPreviousPage }
            nodes {
              \(fields)
            }
          }
        }
        """
    }

    private static let threadFields = """
    children(first: 50, orderBy: createdAt) {
      nodes { id body createdAt user { id name displayName avatarUrl } }
    }
    """

    public static let sessionDocument = """
    query LinUIAgentSession($id: String!) {
      agentSession(id: $id) {
        \(sessionFields)
        thread: comment {
          \(threadFields)
          parent { \(threadFields) }
        }
        head: activities(first: \(activityPageSize)) {
          nodes {
            \(activityFields)
          }
        }
        tail: activities(last: \(activityPageSize)) {
          nodes {
            \(activityFields)
          }
        }
      }
    }
    """

    public static func sessions() -> LinearGraphQLOperation {
        LinearGraphQLOperation(operationName: "LinUIAgentSessions", query: sessionsDocument, variables: [:])
    }

    static func overview() -> LinearGraphQLOperation {
        LinearGraphQLOperation(
            operationName: "LinUIAgentSessions",
            query: listDocument(fields: overviewFields),
            variables: [:]
        )
    }

    static func history(cursor: String, backward: Bool, overview: Bool = false) -> LinearGraphQLOperation {
        let arguments = backward ? "last: \(sessionPageSize), before: $cursor" : "first: \(sessionPageSize), after: $cursor"
        let query = """
        query LinUIAgentSessionHistory($cursor: String!) {
          head: agentSessions(\(arguments), orderBy: updatedAt) {
            pageInfo { startCursor endCursor hasNextPage hasPreviousPage }
            nodes { \(overview ? overviewFields : sessionFields) }
          }
        }
        """
        return LinearGraphQLOperation(
            operationName: "LinUIAgentSessionHistory",
            query: query,
            variables: ["cursor": cursor]
        )
    }

    public static func session(id: String) -> LinearGraphQLOperation {
        LinearGraphQLOperation(
            operationName: "LinUIAgentSession",
            query: sessionDocument,
            variables: ["id": id]
        )
    }
}
