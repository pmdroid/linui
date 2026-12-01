// @generated
// This file was automatically generated and should not be edited.

@_exported import ApolloAPI
@_spi(Execution) @_spi(Unsafe) import ApolloAPI

public extension LinearSchema {
  nonisolated struct UserSummary: LinearSchema.SelectionSet, Fragment {
    public static var fragmentDefinition: StaticString {
      #"fragment UserSummary on User { __typename id displayName avatarUrl }"#
    }

    @_spi(Unsafe) public let __data: DataDict
    @_spi(Unsafe) public init(_dataDict: DataDict) { __data = _dataDict }

    @_spi(Execution) public static var __parentType: any ApolloAPI.ParentType { LinearSchema.Objects.User }
    @_spi(Execution) public static var __selections: [ApolloAPI.Selection] { [
      .field("__typename", String.self),
      .field("id", LinearSchema.ID.self),
      .field("displayName", String.self),
      .field("avatarUrl", String?.self),
    ] }
    @_spi(Execution) public static var __fulfilledFragments: [any ApolloAPI.SelectionSet.Type] { [
      UserSummary.self
    ] }

    public var id: LinearSchema.ID { __data["id"] }
    public var displayName: String { __data["displayName"] }
    public var avatarUrl: String? { __data["avatarUrl"] }
  }

}