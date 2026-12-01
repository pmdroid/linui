// @generated
// This file was automatically generated and should not be edited.

@_spi(Internal) @_spi(Unsafe) import ApolloAPI

public extension LinearSchema {
  nonisolated struct NotificationEntityInput: InputObject {
    @_spi(Unsafe) public private(set) var __data: InputDict

    @_spi(Unsafe) public init(_ data: InputDict) {
      __data = data
    }

    public init(
      id: GraphQLNullable<String> = nil,
      initiativeId: GraphQLNullable<String> = nil,
      initiativeUpdateId: GraphQLNullable<String> = nil,
      issueId: GraphQLNullable<String> = nil,
      oauthClientApprovalId: GraphQLNullable<String> = nil,
      projectId: GraphQLNullable<String> = nil,
      projectUpdateId: GraphQLNullable<String> = nil
    ) {
      __data = InputDict([
        "id": id,
        "initiativeId": initiativeId,
        "initiativeUpdateId": initiativeUpdateId,
        "issueId": issueId,
        "oauthClientApprovalId": oauthClientApprovalId,
        "projectId": projectId,
        "projectUpdateId": projectUpdateId
      ])
    }

    public var id: GraphQLNullable<String> {
      get { __data["id"] }
      set { __data["id"] = newValue }
    }

    public var initiativeId: GraphQLNullable<String> {
      get { __data["initiativeId"] }
      set { __data["initiativeId"] = newValue }
    }

    public var initiativeUpdateId: GraphQLNullable<String> {
      get { __data["initiativeUpdateId"] }
      set { __data["initiativeUpdateId"] = newValue }
    }

    public var issueId: GraphQLNullable<String> {
      get { __data["issueId"] }
      set { __data["issueId"] = newValue }
    }

    public var oauthClientApprovalId: GraphQLNullable<String> {
      get { __data["oauthClientApprovalId"] }
      set { __data["oauthClientApprovalId"] = newValue }
    }

    public var projectId: GraphQLNullable<String> {
      get { __data["projectId"] }
      set { __data["projectId"] = newValue }
    }

    public var projectUpdateId: GraphQLNullable<String> {
      get { __data["projectUpdateId"] }
      set { __data["projectUpdateId"] = newValue }
    }
  }

}