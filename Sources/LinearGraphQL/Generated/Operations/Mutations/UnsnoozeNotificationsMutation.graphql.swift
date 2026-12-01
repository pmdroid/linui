// @generated
// This file was automatically generated and should not be edited.

@_exported import ApolloAPI
@_spi(Execution) @_spi(Unsafe) import ApolloAPI

public extension LinearSchema {
  nonisolated struct UnsnoozeNotificationsMutation: GraphQLMutation {
    public static let operationName: String = "UnsnoozeNotifications"
    public static let operationDocument: ApolloAPI.OperationDocument = .init(
      definition: .init(
        #"mutation UnsnoozeNotifications($input: NotificationEntityInput!, $unsnoozedAt: DateTime!) { notificationUnsnoozeAll(input: $input, unsnoozedAt: $unsnoozedAt) { __typename success notifications { __typename ...NotificationState } } }"#,
        fragments: [NotificationState.self]
      ))

    public var input: NotificationEntityInput
    public var unsnoozedAt: DateTime

    public init(
      input: NotificationEntityInput,
      unsnoozedAt: DateTime
    ) {
      self.input = input
      self.unsnoozedAt = unsnoozedAt
    }

    @_spi(Unsafe) public var __variables: Variables? { [
      "input": input,
      "unsnoozedAt": unsnoozedAt
    ] }

    nonisolated public struct Data: LinearSchema.SelectionSet {
      @_spi(Unsafe) public let __data: DataDict
      @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

      @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Mutation }
      @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
        .field("notificationUnsnoozeAll", NotificationUnsnoozeAll.self, arguments: [
          "input": .variable("input"),
          "unsnoozedAt": .variable("unsnoozedAt")
        ]),
      ] }
      @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
        UnsnoozeNotificationsMutation.Data.self
      ] }

      public var notificationUnsnoozeAll: NotificationUnsnoozeAll { __data["notificationUnsnoozeAll"] }

      /// NotificationUnsnoozeAll
      nonisolated public struct NotificationUnsnoozeAll: LinearSchema.SelectionSet {
        @_spi(Unsafe) public let __data: DataDict
        @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

        @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.NotificationBatchActionPayload }
        @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
          .field("__typename", String.self),
          .field("success", Bool.self),
          .field("notifications", [Notification].self),
        ] }
        @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
          UnsnoozeNotificationsMutation.Data.NotificationUnsnoozeAll.self
        ] }

        public var success: Bool { __data["success"] }
        public var notifications: [Notification] { __data["notifications"] }

        /// NotificationUnsnoozeAll.Notification
        nonisolated public struct Notification: LinearSchema.SelectionSet {
          @_spi(Unsafe) public let __data: DataDict
          @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

          @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Interfaces.Notification }
          @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
            .field("__typename", String.self),
            .fragment(NotificationState.self),
          ] }
          @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
            UnsnoozeNotificationsMutation.Data.NotificationUnsnoozeAll.Notification.self,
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