// @generated
// This file was automatically generated and should not be edited.

@_exported import ApolloAPI
@_spi(Execution) @_spi(Unsafe) import ApolloAPI

public extension LinearSchema {
  nonisolated struct MarkNotificationsReadMutation: GraphQLMutation {
    public static let operationName: String = "MarkNotificationsRead"
    public static let operationDocument: ApolloAPI.OperationDocument = .init(
      definition: .init(
        #"mutation MarkNotificationsRead($input: NotificationEntityInput!, $readAt: DateTime!) { notificationMarkReadAll(input: $input, readAt: $readAt) { __typename success notifications { __typename ...NotificationState } } }"#,
        fragments: [NotificationState.self]
      ))

    public var input: NotificationEntityInput
    public var readAt: DateTime

    public init(
      input: NotificationEntityInput,
      readAt: DateTime
    ) {
      self.input = input
      self.readAt = readAt
    }

    @_spi(Unsafe) public var __variables: Variables? { [
      "input": input,
      "readAt": readAt
    ] }

    nonisolated public struct Data: LinearSchema.SelectionSet {
      @_spi(Unsafe) public let __data: DataDict
      @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

      @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Mutation }
      @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
        .field("notificationMarkReadAll", NotificationMarkReadAll.self, arguments: [
          "input": .variable("input"),
          "readAt": .variable("readAt")
        ]),
      ] }
      @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
        MarkNotificationsReadMutation.Data.self
      ] }

      public var notificationMarkReadAll: NotificationMarkReadAll { __data["notificationMarkReadAll"] }

      /// NotificationMarkReadAll
      nonisolated public struct NotificationMarkReadAll: LinearSchema.SelectionSet {
        @_spi(Unsafe) public let __data: DataDict
        @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

        @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.NotificationBatchActionPayload }
        @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
          .field("__typename", String.self),
          .field("success", Bool.self),
          .field("notifications", [Notification].self),
        ] }
        @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
          MarkNotificationsReadMutation.Data.NotificationMarkReadAll.self
        ] }

        public var success: Bool { __data["success"] }
        public var notifications: [Notification] { __data["notifications"] }

        /// NotificationMarkReadAll.Notification
        nonisolated public struct Notification: LinearSchema.SelectionSet {
          @_spi(Unsafe) public let __data: DataDict
          @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

          @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Interfaces.Notification }
          @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
            .field("__typename", String.self),
            .fragment(NotificationState.self),
          ] }
          @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
            MarkNotificationsReadMutation.Data.NotificationMarkReadAll.Notification.self,
            NotificationState.self
          ] }

          public var id: LinearSchema.ID { __data["id"] }
          public var readAt: LinearSchema.DateTime? { __data["readAt"] }
          public var snoozedUntilAt: LinearSchema.DateTime? { __data["snoozedUntilAt"] }
          public var archivedAt: LinearSchema.DateTime? { __data["archivedAt"] }

          public struct Fragments: FragmentContainer {
            @_spi(Unsafe) public let __data: DataDict
            @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

            public var notificationState: NotificationState { _toFragment() }
          }
        }
      }
    }
  }

}