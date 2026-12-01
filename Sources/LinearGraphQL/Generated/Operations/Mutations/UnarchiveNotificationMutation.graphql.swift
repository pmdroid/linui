// @generated
// This file was automatically generated and should not be edited.

@_exported import ApolloAPI
@_spi(Execution) @_spi(Unsafe) import ApolloAPI

public extension LinearSchema {
  nonisolated struct UnarchiveNotificationMutation: GraphQLMutation {
    public static let operationName: String = "UnarchiveNotification"
    public static let operationDocument: ApolloAPI.OperationDocument = .init(
      definition: .init(
        #"mutation UnarchiveNotification($id: String!) { notificationUnarchive(id: $id) { __typename success entity { __typename ...NotificationState } } }"#,
        fragments: [NotificationState.self]
      ))

    public var id: String

    public init(id: String) {
      self.id = id
    }

    @_spi(Unsafe) public var __variables: Variables? { ["id": id] }

    nonisolated public struct Data: LinearSchema.SelectionSet {
      @_spi(Unsafe) public let __data: DataDict
      @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

      @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.Mutation }
      @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
        .field("notificationUnarchive", NotificationUnarchive.self, arguments: ["id": .variable("id")]),
      ] }
      @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
        UnarchiveNotificationMutation.Data.self
      ] }

      public var notificationUnarchive: NotificationUnarchive { __data["notificationUnarchive"] }

      /// NotificationUnarchive
      nonisolated public struct NotificationUnarchive: LinearSchema.SelectionSet {
        @_spi(Unsafe) public let __data: DataDict
        @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

        @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.NotificationArchivePayload }
        @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
          .field("__typename", String.self),
          .field("success", Bool.self),
          .field("entity", Entity?.self),
        ] }
        @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
          UnarchiveNotificationMutation.Data.NotificationUnarchive.self
        ] }

        public var success: Bool { __data["success"] }
        public var entity: Entity? { __data["entity"] }

        /// NotificationUnarchive.Entity
        nonisolated public struct Entity: LinearSchema.SelectionSet {
          @_spi(Unsafe) public let __data: DataDict
          @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

          @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Interfaces.Notification }
          @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
            .field("__typename", String.self),
            .fragment(NotificationState.self),
          ] }
          @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
            UnarchiveNotificationMutation.Data.NotificationUnarchive.Entity.self,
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