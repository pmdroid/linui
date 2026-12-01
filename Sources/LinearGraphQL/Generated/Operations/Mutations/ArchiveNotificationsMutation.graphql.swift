// @generated
// This file was automatically generated and should not be edited.

@_exported import ApolloAPI
@_spi(Execution) @_spi(Unsafe) import ApolloAPI

public extension LinearSchema {
  nonisolated struct ArchiveNotificationsMutation: GraphQLMutation {
    public static let operationName: String = "ArchiveNotifications"
    public static let operationDocument: ApolloAPI.OperationDocument = .init(
      definition: .init(
        #"mutation ArchiveNotifications($input: NotificationEntityInput!) { notificationArchiveAll(input: $input) { __typename success notifications { __typename ...NotificationState } } }"#,
        fragments: [NotificationState.self]
      ))

    public var input: NotificationEntityInput

    public init(input: NotificationEntityInput) {
      self.input = input
    }

    @_spi(Unsafe) public var __variables: Variables? { ["input": input] }

    nonisolated public struct Data: LinearSchema.SelectionSet {
      @_spi(Unsafe) public let __data: DataDict
      @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

      @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Mutation }
      @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
        .field("notificationArchiveAll", NotificationArchiveAll.self, arguments: ["input": .variable("input")]),
      ] }
      @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
        ArchiveNotificationsMutation.Data.self
      ] }

      public var notificationArchiveAll: NotificationArchiveAll { __data["notificationArchiveAll"] }

      /// NotificationArchiveAll
      nonisolated public struct NotificationArchiveAll: LinearSchema.SelectionSet {
        @_spi(Unsafe) public let __data: DataDict
        @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

        @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.NotificationBatchActionPayload }
        @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
          .field("__typename", String.self),
          .field("success", Bool.self),
          .field("notifications", [Notification].self),
        ] }
        @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
          ArchiveNotificationsMutation.Data.NotificationArchiveAll.self
        ] }

        public var success: Bool { __data["success"] }
        public var notifications: [Notification] { __data["notifications"] }

        /// NotificationArchiveAll.Notification
        nonisolated public struct Notification: LinearSchema.SelectionSet {
          @_spi(Unsafe) public let __data: DataDict
          @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

          @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Interfaces.Notification }
          @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
            .field("__typename", String.self),
            .fragment(NotificationState.self),
          ] }
          @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
            ArchiveNotificationsMutation.Data.NotificationArchiveAll.Notification.self,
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