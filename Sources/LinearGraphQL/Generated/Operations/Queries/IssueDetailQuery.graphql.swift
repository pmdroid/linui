// @generated
// This file was automatically generated and should not be edited.

@_exported import ApolloAPI
@_spi(Execution) @_spi(Unsafe) import ApolloAPI

public extension LinearSchema {
  nonisolated struct IssueDetailQuery: GraphQLQuery {
    public static let operationName: String = "IssueDetail"
    public static let operationDocument: ApolloAPI.OperationDocument = .init(
      definition: .init(
        #"query IssueDetail($id: String!, $commentsFirst: Int = 100) { issue(id: $id) { __typename id identifier title url description priority priorityLabel dueDate state { __typename id name type color } assignee { __typename ...UserSummary } labels { __typename nodes { __typename id name color } } project { __typename id name } team { __typename id key } comments(first: $commentsFirst) { __typename pageInfo { __typename hasNextPage endCursor } nodes { __typename id body createdAt url parent { __typename id } user { __typename ...UserSummary } botActor { __typename id name avatarUrl } } } } }"#,
        fragments: [UserSummary.self]
      ))

    public var id: String
    public var commentsFirst: GraphQLNullable<Int32>

    public init(
      id: String,
      commentsFirst: GraphQLNullable<Int32> = 100
    ) {
      self.id = id
      self.commentsFirst = commentsFirst
    }

    @_spi(Unsafe) public var __variables: Variables? { [
      "id": id,
      "commentsFirst": commentsFirst
    ] }

    nonisolated public struct Data: LinearSchema.SelectionSet {
      @_spi(Unsafe) public let __data: DataDict
      @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

      @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Query }
      @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
        .field("issue", Issue.self, arguments: ["id": .variable("id")]),
      ] }
      @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
        IssueDetailQuery.Data.self
      ] }

      public var issue: Issue { __data["issue"] }

      /// Issue
      nonisolated public struct Issue: LinearSchema.SelectionSet {
        @_spi(Unsafe) public let __data: DataDict
        @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

        @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Issue }
        @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
          .field("__typename", String.self),
          .field("id", LinearSchema.ID.self),
          .field("identifier", String.self),
          .field("title", String.self),
          .field("url", String.self),
          .field("description", String?.self),
          .field("priority", Double.self),
          .field("priorityLabel", String.self),
          .field("dueDate", LinearSchema.TimelessDate?.self),
          .field("state", State.self),
          .field("assignee", Assignee?.self),
          .field("labels", Labels.self),
          .field("project", Project?.self),
          .field("team", Team.self),
          .field("comments", Comments.self, arguments: ["first": .variable("commentsFirst")]),
        ] }
        @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
          IssueDetailQuery.Data.Issue.self
        ] }

        public var id: LinearSchema.ID { __data["id"] }
        public var identifier: String { __data["identifier"] }
        public var title: String { __data["title"] }
        public var url: String { __data["url"] }
        public var description: String? { __data["description"] }
        public var priority: Double { __data["priority"] }
        public var priorityLabel: String { __data["priorityLabel"] }
        public var dueDate: LinearSchema.TimelessDate? { __data["dueDate"] }
        public var state: State { __data["state"] }
        public var assignee: Assignee? { __data["assignee"] }
        public var labels: Labels { __data["labels"] }
        public var project: Project? { __data["project"] }
        public var team: Team { __data["team"] }
        public var comments: Comments { __data["comments"] }

        /// Issue.State
        nonisolated public struct State: LinearSchema.SelectionSet {
          @_spi(Unsafe) public let __data: DataDict
          @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

          @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.WorkflowState }
          @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
            .field("__typename", String.self),
            .field("id", LinearSchema.ID.self),
            .field("name", String.self),
            .field("type", String.self),
            .field("color", String.self),
          ] }
          @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
            IssueDetailQuery.Data.Issue.State.self
          ] }

          public var id: LinearSchema.ID { __data["id"] }
          public var name: String { __data["name"] }
          public var type: String { __data["type"] }
          public var color: String { __data["color"] }
        }

        /// Issue.Assignee
        nonisolated public struct Assignee: LinearSchema.SelectionSet {
          @_spi(Unsafe) public let __data: DataDict
          @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

          @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.User }
          @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
            .field("__typename", String.self),
            .fragment(UserSummary.self),
          ] }
          @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
            IssueDetailQuery.Data.Issue.Assignee.self,
            UserSummary.self
          ] }

          public var id: LinearSchema.ID { __data["id"] }
          public var displayName: String { __data["displayName"] }
          public var avatarUrl: String? { __data["avatarUrl"] }

          public struct Fragments: FragmentContainer {
            @_spi(Unsafe) public let __data: DataDict
            @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

            public var userSummary: UserSummary { _toFragment() }
          }
        }

        /// Issue.Labels
        nonisolated public struct Labels: LinearSchema.SelectionSet {
          @_spi(Unsafe) public let __data: DataDict
          @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

          @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.IssueLabelConnection }
          @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
            .field("__typename", String.self),
            .field("nodes", [Node].self),
          ] }
          @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
            IssueDetailQuery.Data.Issue.Labels.self
          ] }

          public var nodes: [Node] { __data["nodes"] }

          /// Issue.Labels.Node
          nonisolated public struct Node: LinearSchema.SelectionSet {
            @_spi(Unsafe) public let __data: DataDict
            @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

            @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.IssueLabel }
            @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
              .field("__typename", String.self),
              .field("id", LinearSchema.ID.self),
              .field("name", String.self),
              .field("color", String.self),
            ] }
            @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
              IssueDetailQuery.Data.Issue.Labels.Node.self
            ] }

            public var id: LinearSchema.ID { __data["id"] }
            public var name: String { __data["name"] }
            public var color: String { __data["color"] }
          }
        }

        /// Issue.Project
        nonisolated public struct Project: LinearSchema.SelectionSet {
          @_spi(Unsafe) public let __data: DataDict
          @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

          @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Project }
          @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
            .field("__typename", String.self),
            .field("id", LinearSchema.ID.self),
            .field("name", String.self),
          ] }
          @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
            IssueDetailQuery.Data.Issue.Project.self
          ] }

          public var id: LinearSchema.ID { __data["id"] }
          public var name: String { __data["name"] }
        }

        /// Issue.Team
        nonisolated public struct Team: LinearSchema.SelectionSet {
          @_spi(Unsafe) public let __data: DataDict
          @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

          @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Team }
          @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
            .field("__typename", String.self),
            .field("id", LinearSchema.ID.self),
            .field("key", String.self),
          ] }
          @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
            IssueDetailQuery.Data.Issue.Team.self
          ] }

          public var id: LinearSchema.ID { __data["id"] }
          public var key: String { __data["key"] }
        }

        /// Issue.Comments
        nonisolated public struct Comments: LinearSchema.SelectionSet {
          @_spi(Unsafe) public let __data: DataDict
          @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

          @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.CommentConnection }
          @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
            .field("__typename", String.self),
            .field("pageInfo", PageInfo.self),
            .field("nodes", [Node].self),
          ] }
          @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
            IssueDetailQuery.Data.Issue.Comments.self
          ] }

          public var pageInfo: PageInfo { __data["pageInfo"] }
          public var nodes: [Node] { __data["nodes"] }

          /// Issue.Comments.PageInfo
          nonisolated public struct PageInfo: LinearSchema.SelectionSet {
            @_spi(Unsafe) public let __data: DataDict
            @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

            @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.PageInfo }
            @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
              .field("__typename", String.self),
              .field("hasNextPage", Bool.self),
              .field("endCursor", String?.self),
            ] }
            @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
              IssueDetailQuery.Data.Issue.Comments.PageInfo.self
            ] }

            public var hasNextPage: Bool { __data["hasNextPage"] }
            public var endCursor: String? { __data["endCursor"] }
          }

          /// Issue.Comments.Node
          nonisolated public struct Node: LinearSchema.SelectionSet {
            @_spi(Unsafe) public let __data: DataDict
            @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

            @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Comment }
            @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
              .field("__typename", String.self),
              .field("id", LinearSchema.ID.self),
              .field("body", String.self),
              .field("createdAt", LinearSchema.DateTime.self),
              .field("url", String.self),
              .field("parent", Parent?.self),
              .field("user", User?.self),
              .field("botActor", BotActor?.self),
            ] }
            @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
              IssueDetailQuery.Data.Issue.Comments.Node.self
            ] }

            public var id: LinearSchema.ID { __data["id"] }
            public var body: String { __data["body"] }
            public var createdAt: LinearSchema.DateTime { __data["createdAt"] }
            public var url: String { __data["url"] }
            public var parent: Parent? { __data["parent"] }
            public var user: User? { __data["user"] }
            public var botActor: BotActor? { __data["botActor"] }

            /// Issue.Comments.Node.Parent
            nonisolated public struct Parent: LinearSchema.SelectionSet {
              @_spi(Unsafe) public let __data: DataDict
              @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

              @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Comment }
              @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
                .field("__typename", String.self),
                .field("id", LinearSchema.ID.self),
              ] }
              @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
                IssueDetailQuery.Data.Issue.Comments.Node.Parent.self
              ] }

              public var id: LinearSchema.ID { __data["id"] }
            }

            /// Issue.Comments.Node.User
            nonisolated public struct User: LinearSchema.SelectionSet {
              @_spi(Unsafe) public let __data: DataDict
              @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

              @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.User }
              @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
                .field("__typename", String.self),
                .fragment(UserSummary.self),
              ] }
              @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
                IssueDetailQuery.Data.Issue.Comments.Node.User.self,
                UserSummary.self
              ] }

              public var id: LinearSchema.ID { __data["id"] }
              public var displayName: String { __data["displayName"] }
              public var avatarUrl: String? { __data["avatarUrl"] }

              public struct Fragments: FragmentContainer {
                @_spi(Unsafe) public let __data: DataDict
                @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

                public var userSummary: UserSummary { _toFragment() }
              }
            }

            /// Issue.Comments.Node.BotActor
            nonisolated public struct BotActor: LinearSchema.SelectionSet {
              @_spi(Unsafe) public let __data: DataDict
              @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

              @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.ActorBot }
              @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
                .field("__typename", String.self),
                .field("id", LinearSchema.ID?.self),
                .field("name", String?.self),
                .field("avatarUrl", String?.self),
              ] }
              @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
                IssueDetailQuery.Data.Issue.Comments.Node.BotActor.self
              ] }

              public var id: LinearSchema.ID? { __data["id"] }
              public var name: String? { __data["name"] }
              public var avatarUrl: String? { __data["avatarUrl"] }
            }
          }
        }
      }
    }
  }

}