// @generated
// This file was automatically generated and should not be edited.

@_exported import ApolloAPI
@_spi(Execution) @_spi(Unsafe) import ApolloAPI

public extension LinearSchema {
  nonisolated struct InboxQuery: GraphQLQuery {
    public static let operationName: String = "Inbox"
    public static let operationDocument: ApolloAPI.OperationDocument = .init(
      definition: .init(
        #"query Inbox($first: Int!, $after: String) { inboxNotifications(first: $first, after: $after) { __typename pageInfo { __typename hasNextPage endCursor } nodes { __typename ...InboxNotification } } }"#,
        fragments: [InboxNotification.self, UserSummary.self]
      ))

    public var first: Int32
    public var after: GraphQLNullable<String>

    public init(
      first: Int32,
      after: GraphQLNullable<String>
    ) {
      self.first = first
      self.after = after
    }

    @_spi(Unsafe) public var __variables: Variables? { [
      "first": first,
      "after": after
    ] }

    nonisolated public struct Data: LinearSchema.SelectionSet {
      @_spi(Unsafe) public let __data: DataDict
      @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

      @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Query }
      @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
        .field("inboxNotifications", InboxNotifications.self, arguments: [
          "first": .variable("first"),
          "after": .variable("after")
        ]),
      ] }
      @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
        InboxQuery.Data.self
      ] }

      public var inboxNotifications: InboxNotifications { __data["inboxNotifications"] }

      /// InboxNotifications
      nonisolated public struct InboxNotifications: LinearSchema.SelectionSet {
        @_spi(Unsafe) public let __data: DataDict
        @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

        @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.NotificationConnection }
        @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
          .field("__typename", String.self),
          .field("pageInfo", PageInfo.self),
          .field("nodes", [Node].self),
        ] }
        @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
          InboxQuery.Data.InboxNotifications.self
        ] }

        public var pageInfo: PageInfo { __data["pageInfo"] }
        public var nodes: [Node] { __data["nodes"] }

        /// InboxNotifications.PageInfo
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
            InboxQuery.Data.InboxNotifications.PageInfo.self
          ] }

          public var hasNextPage: Bool { __data["hasNextPage"] }
          public var endCursor: String? { __data["endCursor"] }
        }

        /// InboxNotifications.Node
        nonisolated public struct Node: LinearSchema.SelectionSet {
          @_spi(Unsafe) public let __data: DataDict
          @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

          @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Interfaces.Notification }
          @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
            .field("__typename", String.self),
            .fragment(InboxNotification.self),
          ] }
          @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
            InboxQuery.Data.InboxNotifications.Node.self,
            InboxNotification.self
          ] }

          public var id: LinearSchema.ID { __data["id"] }
          public var type: String { __data["type"] }
          public var category: GraphQLEnum<LinearSchema.NotificationCategory> { __data["category"] }
          public var readAt: LinearSchema.DateTime? { __data["readAt"] }
          public var snoozedUntilAt: LinearSchema.DateTime? { __data["snoozedUntilAt"] }
          public var archivedAt: LinearSchema.DateTime? { __data["archivedAt"] }
          public var createdAt: LinearSchema.DateTime { __data["createdAt"] }
          public var updatedAt: LinearSchema.DateTime { __data["updatedAt"] }
          public var actor: Actor? { __data["actor"] }
          public var botActor: BotActor? { __data["botActor"] }
          public var externalUserActor: ExternalUserActor? { __data["externalUserActor"] }

          public var asIssueNotification: AsIssueNotification? { _asInlineFragment() }
          public var asProjectNotification: AsProjectNotification? { _asInlineFragment() }
          public var asPullRequestNotification: AsPullRequestNotification? { _asInlineFragment() }
          public var asDocumentNotification: AsDocumentNotification? { _asInlineFragment() }
          public var asInitiativeNotification: AsInitiativeNotification? { _asInlineFragment() }

          public struct Fragments: FragmentContainer {
            @_spi(Unsafe) public let __data: DataDict
            @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

            public var inboxNotification: InboxNotification { _toFragment() }
          }

          public typealias Actor = InboxNotification.Actor

          public typealias BotActor = InboxNotification.BotActor

          public typealias ExternalUserActor = InboxNotification.ExternalUserActor

          /// InboxNotifications.Node.AsIssueNotification
          nonisolated public struct AsIssueNotification: LinearSchema.InlineFragment, ApolloAPI.CompositeInlineFragment {
            @_spi(Unsafe) public let __data: DataDict
            @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

            public typealias RootEntityType = InboxQuery.Data.InboxNotifications.Node
            @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.IssueNotification }
            @_spi(Execution) public static var __mergedSources: [any ApolloAPI.SelectionSet.Type] { [
              InboxQuery.Data.InboxNotifications.Node.self,
              InboxNotification.self,
              InboxNotification.AsIssueNotification.self
            ] }
            @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
              InboxQuery.Data.InboxNotifications.Node.self,
              InboxQuery.Data.InboxNotifications.Node.AsIssueNotification.self,
              InboxNotification.self,
              InboxNotification.AsIssueNotification.self
            ] }

            public var id: LinearSchema.ID { __data["id"] }
            public var type: String { __data["type"] }
            public var category: GraphQLEnum<LinearSchema.NotificationCategory> { __data["category"] }
            public var readAt: LinearSchema.DateTime? { __data["readAt"] }
            public var snoozedUntilAt: LinearSchema.DateTime? { __data["snoozedUntilAt"] }
            public var archivedAt: LinearSchema.DateTime? { __data["archivedAt"] }
            public var createdAt: LinearSchema.DateTime { __data["createdAt"] }
            public var updatedAt: LinearSchema.DateTime { __data["updatedAt"] }
            public var actor: Actor? { __data["actor"] }
            public var botActor: BotActor? { __data["botActor"] }
            public var externalUserActor: ExternalUserActor? { __data["externalUserActor"] }
            public var reactionEmoji: String? { __data["reactionEmoji"] }
            public var comment: Comment? { __data["comment"] }
            public var issue: Issue { __data["issue"] }

            public struct Fragments: FragmentContainer {
              @_spi(Unsafe) public let __data: DataDict
              @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

              public var inboxNotification: InboxNotification { _toFragment() }
            }

            public typealias Actor = InboxNotification.Actor

            public typealias BotActor = InboxNotification.BotActor

            public typealias ExternalUserActor = InboxNotification.ExternalUserActor

            public typealias Comment = InboxNotification.AsIssueNotification.Comment

            public typealias Issue = InboxNotification.AsIssueNotification.Issue
          }

          /// InboxNotifications.Node.AsProjectNotification
          nonisolated public struct AsProjectNotification: LinearSchema.InlineFragment, ApolloAPI.CompositeInlineFragment {
            @_spi(Unsafe) public let __data: DataDict
            @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

            public typealias RootEntityType = InboxQuery.Data.InboxNotifications.Node
            @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.ProjectNotification }
            @_spi(Execution) public static var __mergedSources: [any ApolloAPI.SelectionSet.Type] { [
              InboxQuery.Data.InboxNotifications.Node.self,
              InboxNotification.self,
              InboxNotification.AsProjectNotification.self
            ] }
            @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
              InboxQuery.Data.InboxNotifications.Node.self,
              InboxQuery.Data.InboxNotifications.Node.AsProjectNotification.self,
              InboxNotification.self,
              InboxNotification.AsProjectNotification.self
            ] }

            public var id: LinearSchema.ID { __data["id"] }
            public var type: String { __data["type"] }
            public var category: GraphQLEnum<LinearSchema.NotificationCategory> { __data["category"] }
            public var readAt: LinearSchema.DateTime? { __data["readAt"] }
            public var snoozedUntilAt: LinearSchema.DateTime? { __data["snoozedUntilAt"] }
            public var archivedAt: LinearSchema.DateTime? { __data["archivedAt"] }
            public var createdAt: LinearSchema.DateTime { __data["createdAt"] }
            public var updatedAt: LinearSchema.DateTime { __data["updatedAt"] }
            public var actor: Actor? { __data["actor"] }
            public var botActor: BotActor? { __data["botActor"] }
            public var externalUserActor: ExternalUserActor? { __data["externalUserActor"] }
            public var reactionEmoji: String? { __data["reactionEmoji"] }
            public var comment: Comment? { __data["comment"] }
            public var project: Project { __data["project"] }
            public var projectUpdate: ProjectUpdate? { __data["projectUpdate"] }

            public struct Fragments: FragmentContainer {
              @_spi(Unsafe) public let __data: DataDict
              @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

              public var inboxNotification: InboxNotification { _toFragment() }
            }

            public typealias Actor = InboxNotification.Actor

            public typealias BotActor = InboxNotification.BotActor

            public typealias ExternalUserActor = InboxNotification.ExternalUserActor

            public typealias Comment = InboxNotification.AsProjectNotification.Comment

            public typealias Project = InboxNotification.AsProjectNotification.Project

            public typealias ProjectUpdate = InboxNotification.AsProjectNotification.ProjectUpdate
          }

          /// InboxNotifications.Node.AsPullRequestNotification
          nonisolated public struct AsPullRequestNotification: LinearSchema.InlineFragment, ApolloAPI.CompositeInlineFragment {
            @_spi(Unsafe) public let __data: DataDict
            @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

            public typealias RootEntityType = InboxQuery.Data.InboxNotifications.Node
            @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.PullRequestNotification }
            @_spi(Execution) public static var __mergedSources: [any ApolloAPI.SelectionSet.Type] { [
              InboxQuery.Data.InboxNotifications.Node.self,
              InboxNotification.self,
              InboxNotification.AsPullRequestNotification.self
            ] }
            @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
              InboxQuery.Data.InboxNotifications.Node.self,
              InboxQuery.Data.InboxNotifications.Node.AsPullRequestNotification.self,
              InboxNotification.self,
              InboxNotification.AsPullRequestNotification.self
            ] }

            public var id: LinearSchema.ID { __data["id"] }
            public var type: String { __data["type"] }
            public var category: GraphQLEnum<LinearSchema.NotificationCategory> { __data["category"] }
            public var readAt: LinearSchema.DateTime? { __data["readAt"] }
            public var snoozedUntilAt: LinearSchema.DateTime? { __data["snoozedUntilAt"] }
            public var archivedAt: LinearSchema.DateTime? { __data["archivedAt"] }
            public var createdAt: LinearSchema.DateTime { __data["createdAt"] }
            public var updatedAt: LinearSchema.DateTime { __data["updatedAt"] }
            public var actor: Actor? { __data["actor"] }
            public var botActor: BotActor? { __data["botActor"] }
            public var externalUserActor: ExternalUserActor? { __data["externalUserActor"] }
            public var pullRequestId: String { __data["pullRequestId"] }
            public var pullRequestCommentId: String? { __data["pullRequestCommentId"] }

            public struct Fragments: FragmentContainer {
              @_spi(Unsafe) public let __data: DataDict
              @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

              public var inboxNotification: InboxNotification { _toFragment() }
            }

            public typealias Actor = InboxNotification.Actor

            public typealias BotActor = InboxNotification.BotActor

            public typealias ExternalUserActor = InboxNotification.ExternalUserActor
          }

          /// InboxNotifications.Node.AsDocumentNotification
          nonisolated public struct AsDocumentNotification: LinearSchema.InlineFragment, ApolloAPI.CompositeInlineFragment {
            @_spi(Unsafe) public let __data: DataDict
            @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

            public typealias RootEntityType = InboxQuery.Data.InboxNotifications.Node
            @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.DocumentNotification }
            @_spi(Execution) public static var __mergedSources: [any ApolloAPI.SelectionSet.Type] { [
              InboxQuery.Data.InboxNotifications.Node.self,
              InboxNotification.self,
              InboxNotification.AsDocumentNotification.self
            ] }
            @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
              InboxQuery.Data.InboxNotifications.Node.self,
              InboxQuery.Data.InboxNotifications.Node.AsDocumentNotification.self,
              InboxNotification.self,
              InboxNotification.AsDocumentNotification.self
            ] }

            public var id: LinearSchema.ID { __data["id"] }
            public var type: String { __data["type"] }
            public var category: GraphQLEnum<LinearSchema.NotificationCategory> { __data["category"] }
            public var readAt: LinearSchema.DateTime? { __data["readAt"] }
            public var snoozedUntilAt: LinearSchema.DateTime? { __data["snoozedUntilAt"] }
            public var archivedAt: LinearSchema.DateTime? { __data["archivedAt"] }
            public var createdAt: LinearSchema.DateTime { __data["createdAt"] }
            public var updatedAt: LinearSchema.DateTime { __data["updatedAt"] }
            public var actor: Actor? { __data["actor"] }
            public var botActor: BotActor? { __data["botActor"] }
            public var externalUserActor: ExternalUserActor? { __data["externalUserActor"] }
            public var documentId: String { __data["documentId"] }
            public var commentId: String? { __data["commentId"] }

            public struct Fragments: FragmentContainer {
              @_spi(Unsafe) public let __data: DataDict
              @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

              public var inboxNotification: InboxNotification { _toFragment() }
            }

            public typealias Actor = InboxNotification.Actor

            public typealias BotActor = InboxNotification.BotActor

            public typealias ExternalUserActor = InboxNotification.ExternalUserActor
          }

          /// InboxNotifications.Node.AsInitiativeNotification
          nonisolated public struct AsInitiativeNotification: LinearSchema.InlineFragment, ApolloAPI.CompositeInlineFragment {
            @_spi(Unsafe) public let __data: DataDict
            @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

            public typealias RootEntityType = InboxQuery.Data.InboxNotifications.Node
            @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.InitiativeNotification }
            @_spi(Execution) public static var __mergedSources: [any ApolloAPI.SelectionSet.Type] { [
              InboxQuery.Data.InboxNotifications.Node.self,
              InboxNotification.self,
              InboxNotification.AsInitiativeNotification.self
            ] }
            @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
              InboxQuery.Data.InboxNotifications.Node.self,
              InboxQuery.Data.InboxNotifications.Node.AsInitiativeNotification.self,
              InboxNotification.self,
              InboxNotification.AsInitiativeNotification.self
            ] }

            public var id: LinearSchema.ID { __data["id"] }
            public var type: String { __data["type"] }
            public var category: GraphQLEnum<LinearSchema.NotificationCategory> { __data["category"] }
            public var readAt: LinearSchema.DateTime? { __data["readAt"] }
            public var snoozedUntilAt: LinearSchema.DateTime? { __data["snoozedUntilAt"] }
            public var archivedAt: LinearSchema.DateTime? { __data["archivedAt"] }
            public var createdAt: LinearSchema.DateTime { __data["createdAt"] }
            public var updatedAt: LinearSchema.DateTime { __data["updatedAt"] }
            public var actor: Actor? { __data["actor"] }
            public var botActor: BotActor? { __data["botActor"] }
            public var externalUserActor: ExternalUserActor? { __data["externalUserActor"] }
            public var comment: Comment? { __data["comment"] }
            public var initiative: Initiative? { __data["initiative"] }
            public var initiativeUpdate: InitiativeUpdate? { __data["initiativeUpdate"] }

            public struct Fragments: FragmentContainer {
              @_spi(Unsafe) public let __data: DataDict
              @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

              public var inboxNotification: InboxNotification { _toFragment() }
            }

            public typealias Actor = InboxNotification.Actor

            public typealias BotActor = InboxNotification.BotActor

            public typealias ExternalUserActor = InboxNotification.ExternalUserActor

            public typealias Comment = InboxNotification.AsInitiativeNotification.Comment

            public typealias Initiative = InboxNotification.AsInitiativeNotification.Initiative

            public typealias InitiativeUpdate = InboxNotification.AsInitiativeNotification.InitiativeUpdate
          }
        }
      }
    }
  }

}