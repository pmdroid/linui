// @generated
// This file was automatically generated and should not be edited.

@_exported import ApolloAPI
@_spi(Execution) @_spi(Unsafe) import ApolloAPI

public extension LinearSchema {
  nonisolated struct NotificationState: LinearSchema.SelectionSet, Fragment {
    public static var fragmentDefinition: StaticString {
      #"fragment NotificationState on Notification { __typename id readAt snoozedUntilAt archivedAt }"#
    }

    @_spi(Unsafe) public let __data: DataDict
    @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

    @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Interfaces.Notification }
    @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
      .field("__typename", String.self),
      .field("id", LinearSchema.ID.self),
      .field("readAt", LinearSchema.DateTime?.self),
      .field("snoozedUntilAt", LinearSchema.DateTime?.self),
      .field("archivedAt", LinearSchema.DateTime?.self),
    ] }
    @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
      NotificationState.self
    ] }

    public var id: LinearSchema.ID { __data["id"] }
    public var readAt: LinearSchema.DateTime? { __data["readAt"] }
    public var snoozedUntilAt: LinearSchema.DateTime? { __data["snoozedUntilAt"] }
    public var archivedAt: LinearSchema.DateTime? { __data["archivedAt"] }
  }

}