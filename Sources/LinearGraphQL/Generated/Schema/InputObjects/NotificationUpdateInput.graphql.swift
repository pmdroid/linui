// @generated
// This file was automatically generated and should not be edited.

@_spi(Internal) @_spi(Unsafe) import ApolloAPI

public extension LinearSchema {
  nonisolated struct NotificationUpdateInput: InputObject {
    @_spi(Unsafe) public private(set) var __data: InputDict

    @_spi(Unsafe) public init(_ data: InputDict) {
      __data = data
    }

    public init(
      initiativeUpdateId: GraphQLNullable<String> = nil,
      projectUpdateId: GraphQLNullable<String> = nil,
      readAt: GraphQLNullable<DateTime> = nil,
      snoozedUntilAt: GraphQLNullable<DateTime> = nil
    ) {
      __data = InputDict([
        "initiativeUpdateId": initiativeUpdateId,
        "projectUpdateId": projectUpdateId,
        "readAt": readAt,
        "snoozedUntilAt": snoozedUntilAt
      ])
    }

    public var initiativeUpdateId: GraphQLNullable<String> {
      get { __data["initiativeUpdateId"] }
      set { __data["initiativeUpdateId"] = newValue }
    }

    public var projectUpdateId: GraphQLNullable<String> {
      get { __data["projectUpdateId"] }
      set { __data["projectUpdateId"] = newValue }
    }

    public var readAt: GraphQLNullable<DateTime> {
      get { __data["readAt"] }
      set { __data["readAt"] = newValue }
    }

    public var snoozedUntilAt: GraphQLNullable<DateTime> {
      get { __data["snoozedUntilAt"] }
      set { __data["snoozedUntilAt"] = newValue }
    }
  }

}