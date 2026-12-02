// @generated
// This file was automatically generated and should not be edited.

@_exported import ApolloAPI
@_spi(Execution) @_spi(Unsafe) import ApolloAPI

public extension LinearSchema {
  nonisolated struct InboxNotification: LinearSchema.SelectionSet, Fragment {
    public static var fragmentDefinition: StaticString {
      #"fragment InboxNotification on Notification { __typename id type category readAt snoozedUntilAt archivedAt createdAt updatedAt actor { __typename ...UserSummary } botActor { __typename id name avatarUrl } externalUserActor { __typename id name avatarUrl } ... on IssueNotification { reactionEmoji comment { __typename id body parent { __typename id } } issue { __typename id identifier priority priorityLabel title url project { __typename id name } team { __typename id key } } } ... on ProjectNotification { reactionEmoji comment { __typename id body } project { __typename id name } projectUpdate { __typename id body } } ... on PullRequestNotification { pullRequestId pullRequestCommentId } ... on DocumentNotification { documentId commentId } ... on InitiativeNotification { comment { __typename id body } initiative { __typename id name } initiativeUpdate { __typename id body } } }"#
    }

    @_spi(Unsafe) public let __data: DataDict
    @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

    @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Interfaces.Notification }
    @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
      .field("__typename", String.self),
      .field("id", LinearSchema.ID.self),
      .field("type", String.self),
      .field("category", GraphQLEnum<LinearSchema.NotificationCategory>.self),
      .field("readAt", LinearSchema.DateTime?.self),
      .field("snoozedUntilAt", LinearSchema.DateTime?.self),
      .field("archivedAt", LinearSchema.DateTime?.self),
      .field("createdAt", LinearSchema.DateTime.self),
      .field("updatedAt", LinearSchema.DateTime.self),
      .field("actor", Actor?.self),
      .field("botActor", BotActor?.self),
      .field("externalUserActor", ExternalUserActor?.self),
      .inlineFragment(AsIssueNotification.self),
      .inlineFragment(AsProjectNotification.self),
      .inlineFragment(AsPullRequestNotification.self),
      .inlineFragment(AsDocumentNotification.self),
      .inlineFragment(AsInitiativeNotification.self),
    ] }
    @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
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

    /// Actor
    nonisolated public struct Actor: LinearSchema.SelectionSet {
      @_spi(Unsafe) public let __data: DataDict
      @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

      @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.User }
      @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
        .field("__typename", String.self),
        .fragment(UserSummary.self),
      ] }
      @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
        InboxNotification.Actor.self,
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

    /// BotActor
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
        InboxNotification.BotActor.self
      ] }

      public var id: LinearSchema.ID? { __data["id"] }
      public var name: String? { __data["name"] }
      public var avatarUrl: String? { __data["avatarUrl"] }
    }

    /// ExternalUserActor
    nonisolated public struct ExternalUserActor: LinearSchema.SelectionSet {
      @_spi(Unsafe) public let __data: DataDict
      @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

      @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.ExternalUser }
      @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
        .field("__typename", String.self),
        .field("id", LinearSchema.ID.self),
        .field("name", String.self),
        .field("avatarUrl", String?.self),
      ] }
      @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
        InboxNotification.ExternalUserActor.self
      ] }

      public var id: LinearSchema.ID { __data["id"] }
      public var name: String { __data["name"] }
      public var avatarUrl: String? { __data["avatarUrl"] }
    }

    /// AsIssueNotification
    nonisolated public struct AsIssueNotification: LinearSchema.InlineFragment {
      @_spi(Unsafe) public let __data: DataDict
      @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

      public typealias RootEntityType = InboxNotification
      @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.IssueNotification }
      @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
        .field("reactionEmoji", String?.self),
        .field("comment", Comment?.self),
        .field("issue", Issue.self),
      ] }
      @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
        InboxNotification.self,
        InboxNotification.AsIssueNotification.self
      ] }

      public var reactionEmoji: String? { __data["reactionEmoji"] }
      public var comment: Comment? { __data["comment"] }
      public var issue: Issue { __data["issue"] }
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

      /// AsIssueNotification.Comment
      nonisolated public struct Comment: LinearSchema.SelectionSet {
        @_spi(Unsafe) public let __data: DataDict
        @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

        @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Comment }
        @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
          .field("__typename", String.self),
          .field("id", LinearSchema.ID.self),
          .field("body", String.self),
          .field("parent", Parent?.self),
        ] }
        @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
          InboxNotification.AsIssueNotification.Comment.self
        ] }

        public var id: LinearSchema.ID { __data["id"] }
        public var body: String { __data["body"] }
        public var parent: Parent? { __data["parent"] }

        /// AsIssueNotification.Comment.Parent
        nonisolated public struct Parent: LinearSchema.SelectionSet {
          @_spi(Unsafe) public let __data: DataDict
          @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

          @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Comment }
          @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
            .field("__typename", String.self),
            .field("id", LinearSchema.ID.self),
          ] }
          @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
            InboxNotification.AsIssueNotification.Comment.Parent.self
          ] }

          public var id: LinearSchema.ID { __data["id"] }
        }
      }

      /// AsIssueNotification.Issue
      nonisolated public struct Issue: LinearSchema.SelectionSet {
        @_spi(Unsafe) public let __data: DataDict
        @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

        @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Issue }
        @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
          .field("__typename", String.self),
          .field("id", LinearSchema.ID.self),
          .field("identifier", String.self),
          .field("priority", Double.self),
          .field("priorityLabel", String.self),
          .field("title", String.self),
          .field("url", String.self),
          .field("project", Project?.self),
          .field("team", Team.self),
        ] }
        @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
          InboxNotification.AsIssueNotification.Issue.self
        ] }

        public var id: LinearSchema.ID { __data["id"] }
        public var identifier: String { __data["identifier"] }
        public var priority: Double { __data["priority"] }
        public var priorityLabel: String { __data["priorityLabel"] }
        public var title: String { __data["title"] }
        public var url: String { __data["url"] }
        public var project: Project? { __data["project"] }
        public var team: Team { __data["team"] }

        /// AsIssueNotification.Issue.Project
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
            InboxNotification.AsIssueNotification.Issue.Project.self
          ] }

          public var id: LinearSchema.ID { __data["id"] }
          public var name: String { __data["name"] }
        }

        /// AsIssueNotification.Issue.Team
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
            InboxNotification.AsIssueNotification.Issue.Team.self
          ] }

          public var id: LinearSchema.ID { __data["id"] }
          public var key: String { __data["key"] }
        }
      }

      public typealias Actor = InboxNotification.Actor

      public typealias BotActor = InboxNotification.BotActor

      public typealias ExternalUserActor = InboxNotification.ExternalUserActor
    }

    /// AsProjectNotification
    nonisolated public struct AsProjectNotification: LinearSchema.InlineFragment {
      @_spi(Unsafe) public let __data: DataDict
      @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

      public typealias RootEntityType = InboxNotification
      @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.ProjectNotification }
      @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
        .field("reactionEmoji", String?.self),
        .field("comment", Comment?.self),
        .field("project", Project.self),
        .field("projectUpdate", ProjectUpdate?.self),
      ] }
      @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
        InboxNotification.self,
        InboxNotification.AsProjectNotification.self
      ] }

      public var reactionEmoji: String? { __data["reactionEmoji"] }
      public var comment: Comment? { __data["comment"] }
      public var project: Project { __data["project"] }
      public var projectUpdate: ProjectUpdate? { __data["projectUpdate"] }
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

      /// AsProjectNotification.Comment
      nonisolated public struct Comment: LinearSchema.SelectionSet {
        @_spi(Unsafe) public let __data: DataDict
        @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

        @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Comment }
        @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
          .field("__typename", String.self),
          .field("id", LinearSchema.ID.self),
          .field("body", String.self),
        ] }
        @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
          InboxNotification.AsProjectNotification.Comment.self
        ] }

        public var id: LinearSchema.ID { __data["id"] }
        public var body: String { __data["body"] }
      }

      /// AsProjectNotification.Project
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
          InboxNotification.AsProjectNotification.Project.self
        ] }

        public var id: LinearSchema.ID { __data["id"] }
        public var name: String { __data["name"] }
      }

      /// AsProjectNotification.ProjectUpdate
      nonisolated public struct ProjectUpdate: LinearSchema.SelectionSet {
        @_spi(Unsafe) public let __data: DataDict
        @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

        @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.ProjectUpdate }
        @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
          .field("__typename", String.self),
          .field("id", LinearSchema.ID.self),
          .field("body", String.self),
        ] }
        @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
          InboxNotification.AsProjectNotification.ProjectUpdate.self
        ] }

        public var id: LinearSchema.ID { __data["id"] }
        public var body: String { __data["body"] }
      }

      public typealias Actor = InboxNotification.Actor

      public typealias BotActor = InboxNotification.BotActor

      public typealias ExternalUserActor = InboxNotification.ExternalUserActor
    }

    /// AsPullRequestNotification
    nonisolated public struct AsPullRequestNotification: LinearSchema.InlineFragment {
      @_spi(Unsafe) public let __data: DataDict
      @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

      public typealias RootEntityType = InboxNotification
      @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.PullRequestNotification }
      @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
        .field("pullRequestId", String.self),
        .field("pullRequestCommentId", String?.self),
      ] }
      @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
        InboxNotification.self,
        InboxNotification.AsPullRequestNotification.self
      ] }

      public var pullRequestId: String { __data["pullRequestId"] }
      public var pullRequestCommentId: String? { __data["pullRequestCommentId"] }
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

      public typealias Actor = InboxNotification.Actor

      public typealias BotActor = InboxNotification.BotActor

      public typealias ExternalUserActor = InboxNotification.ExternalUserActor
    }

    /// AsDocumentNotification
    nonisolated public struct AsDocumentNotification: LinearSchema.InlineFragment {
      @_spi(Unsafe) public let __data: DataDict
      @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

      public typealias RootEntityType = InboxNotification
      @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.DocumentNotification }
      @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
        .field("documentId", String.self),
        .field("commentId", String?.self),
      ] }
      @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
        InboxNotification.self,
        InboxNotification.AsDocumentNotification.self
      ] }

      public var documentId: String { __data["documentId"] }
      public var commentId: String? { __data["commentId"] }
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

      public typealias Actor = InboxNotification.Actor

      public typealias BotActor = InboxNotification.BotActor

      public typealias ExternalUserActor = InboxNotification.ExternalUserActor
    }

    /// AsInitiativeNotification
    nonisolated public struct AsInitiativeNotification: LinearSchema.InlineFragment {
      @_spi(Unsafe) public let __data: DataDict
      @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

      public typealias RootEntityType = InboxNotification
      @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.InitiativeNotification }
      @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
        .field("comment", Comment?.self),
        .field("initiative", Initiative?.self),
        .field("initiativeUpdate", InitiativeUpdate?.self),
      ] }
      @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
        InboxNotification.self,
        InboxNotification.AsInitiativeNotification.self
      ] }

      public var comment: Comment? { __data["comment"] }
      public var initiative: Initiative? { __data["initiative"] }
      public var initiativeUpdate: InitiativeUpdate? { __data["initiativeUpdate"] }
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

      /// AsInitiativeNotification.Comment
      nonisolated public struct Comment: LinearSchema.SelectionSet {
        @_spi(Unsafe) public let __data: DataDict
        @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

        @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Comment }
        @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
          .field("__typename", String.self),
          .field("id", LinearSchema.ID.self),
          .field("body", String.self),
        ] }
        @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
          InboxNotification.AsInitiativeNotification.Comment.self
        ] }

        public var id: LinearSchema.ID { __data["id"] }
        public var body: String { __data["body"] }
      }

      /// AsInitiativeNotification.Initiative
      nonisolated public struct Initiative: LinearSchema.SelectionSet {
        @_spi(Unsafe) public let __data: DataDict
        @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

        @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Initiative }
        @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
          .field("__typename", String.self),
          .field("id", LinearSchema.ID.self),
          .field("name", String.self),
        ] }
        @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
          InboxNotification.AsInitiativeNotification.Initiative.self
        ] }

        public var id: LinearSchema.ID { __data["id"] }
        public var name: String { __data["name"] }
      }

      /// AsInitiativeNotification.InitiativeUpdate
      nonisolated public struct InitiativeUpdate: LinearSchema.SelectionSet {
        @_spi(Unsafe) public let __data: DataDict
        @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

        @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.InitiativeUpdate }
        @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
          .field("__typename", String.self),
          .field("id", LinearSchema.ID.self),
          .field("body", String.self),
        ] }
        @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
          InboxNotification.AsInitiativeNotification.InitiativeUpdate.self
        ] }

        public var id: LinearSchema.ID { __data["id"] }
        public var body: String { __data["body"] }
      }

      public typealias Actor = InboxNotification.Actor

      public typealias BotActor = InboxNotification.BotActor

      public typealias ExternalUserActor = InboxNotification.ExternalUserActor
    }
  }

}