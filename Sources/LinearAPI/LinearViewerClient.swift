import Foundation
import LinUICore
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Asks Linear who is signed in: the `viewer` and their workspace.
///
/// Pass an `AuthorizedTransport` so the request carries the bearer token.
/// The Settings window shows the result.
public struct LinearViewerClient: AccountFetching {
    private let transport: any HTTPTransport
    private let endpoint: URL

    public init(transport: any HTTPTransport, endpoint: URL = LinearEndpoint.graphql) {
        self.transport = transport
        self.endpoint = endpoint
    }

    /// Checked against Linear's schema: `viewer: User!`, `User.organization:
    /// Organization!`, and `Organization.urlKey: String!`.
    public static let viewerQuery = """
    query LinUIViewer {
      viewer {
        id
        name
        displayName
        email
        avatarUrl
        organization { id name urlKey }
      }
    }
    """

    public func fetchAccount() async throws -> LinearAccount {
        let (data, response) = try await transport.send(makeRequest())
        return try Self.decode(data, statusCode: response.statusCode)
    }

    func makeRequest() throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(ViewerRequest(query: Self.viewerQuery))
        return request
    }

    static func decode(_ data: Data, statusCode: Int) throws -> LinearAccount {
        let envelope: ViewerEnvelope
        do {
            envelope = try JSONDecoder().decode(ViewerEnvelope.self, from: data)
        } catch {
            throw LinearHTTPError(
                statusCode: statusCode,
                message: (200 ..< 300).contains(statusCode)
                    ? "Linear sent an account response LinUI couldn't read."
                    : "Linear answered HTTP \(statusCode)."
            )
        }
        guard let viewer = envelope.data?.viewer else {
            let message = envelope.errors?.first?.message ?? "Linear sent no account details."
            throw LinearHTTPError(statusCode: statusCode, message: message)
        }
        return LinearAccount(
            userID: viewer.id,
            name: viewer.name,
            displayName: viewer.displayName,
            email: viewer.email,
            avatarURL: viewer.avatarUrl.flatMap { URL(string: $0) },
            workspaceID: viewer.organization.id,
            workspaceName: viewer.organization.name,
            workspaceURLKey: viewer.organization.urlKey
        )
    }
}

private struct ViewerRequest: Encodable {
    var query: String
}

private struct ViewerEnvelope: Decodable {
    var data: ViewerData?
    var errors: [ViewerError]?
}

private struct ViewerData: Decodable {
    var viewer: Viewer?
}

private struct ViewerError: Decodable {
    var message: String?
}

private struct Viewer: Decodable {
    var id: String
    var name: String
    var displayName: String
    var email: String
    var avatarUrl: String?
    var organization: Organization
}

private struct Organization: Decodable {
    var id: String
    var name: String
    var urlKey: String
}
