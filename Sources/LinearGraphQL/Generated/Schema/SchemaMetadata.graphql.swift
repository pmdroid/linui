// @generated
// This file was automatically generated and should not be edited.

import ApolloAPI

nonisolated public protocol LinearSchema_SelectionSet: ApolloAPI.SelectionSet & ApolloAPI.RootSelectionSet
where Schema == LinearSchema.SchemaMetadata {}

nonisolated public protocol LinearSchema_InlineFragment: ApolloAPI.SelectionSet & ApolloAPI.InlineFragment
where Schema == LinearSchema.SchemaMetadata {}

nonisolated public protocol LinearSchema_MutableSelectionSet: ApolloAPI.MutableRootSelectionSet
where Schema == LinearSchema.SchemaMetadata {}

nonisolated public protocol LinearSchema_MutableInlineFragment: ApolloAPI.MutableSelectionSet & ApolloAPI.InlineFragment
where Schema == LinearSchema.SchemaMetadata {}

public extension LinearSchema {
  typealias SelectionSet = LinearSchema_SelectionSet

  typealias InlineFragment = LinearSchema_InlineFragment

  typealias MutableSelectionSet = LinearSchema_MutableSelectionSet

  typealias MutableInlineFragment = LinearSchema_MutableInlineFragment

  nonisolated enum SchemaMetadata: ApolloAPI.SchemaMetadata {
    public static let configuration: any ApolloAPI.SchemaConfiguration.Type = SchemaConfiguration.self

    private static let objectTypeMap: [String: ApolloAPI.Object] = [
      "ActorBot": LinearSchema.Objects.ActorBot,
      "Comment": LinearSchema.Objects.Comment,
      "CommentConnection": LinearSchema.Objects.CommentConnection,
      "DocumentNotification": LinearSchema.Objects.DocumentNotification,
      "ExternalUser": LinearSchema.Objects.ExternalUser,
      "Initiative": LinearSchema.Objects.Initiative,
      "InitiativeNotification": LinearSchema.Objects.InitiativeNotification,
      "InitiativeUpdate": LinearSchema.Objects.InitiativeUpdate,
      "Issue": LinearSchema.Objects.Issue,
      "IssueLabel": LinearSchema.Objects.IssueLabel,
      "IssueLabelConnection": LinearSchema.Objects.IssueLabelConnection,
      "IssueNotification": LinearSchema.Objects.IssueNotification,
      "Mutation": LinearSchema.Objects.Mutation,
      "NotificationArchivePayload": LinearSchema.Objects.NotificationArchivePayload,
      "NotificationBatchActionPayload": LinearSchema.Objects.NotificationBatchActionPayload,
      "NotificationConnection": LinearSchema.Objects.NotificationConnection,
      "NotificationPayload": LinearSchema.Objects.NotificationPayload,
      "PageInfo": LinearSchema.Objects.PageInfo,
      "Project": LinearSchema.Objects.Project,
      "ProjectNotification": LinearSchema.Objects.ProjectNotification,
      "ProjectUpdate": LinearSchema.Objects.ProjectUpdate,
      "PullRequestNotification": LinearSchema.Objects.PullRequestNotification,
      "Query": LinearSchema.Objects.Query,
      "Team": LinearSchema.Objects.Team,
      "User": LinearSchema.Objects.User,
      "WorkflowState": LinearSchema.Objects.WorkflowState
    ]

    @_spi(Execution) public static func objectType(forTypename typename: String) -> ApolloAPI.Object? {
      objectTypeMap[typename]
    }
  }

  nonisolated enum Objects {}
  nonisolated enum Interfaces {}
  nonisolated enum Unions {}

}