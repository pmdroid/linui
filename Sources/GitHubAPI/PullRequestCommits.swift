import Foundation

/// One commit of a pull request, from `GET /repos/{owner}/{repo}/pulls/{n}/commits`.
public struct PullRequestCommit: Equatable, Sendable, Identifiable {
    public var sha: String
    /// The full commit message: headline, blank line, body.
    public var message: String
    /// The GitHub account the commit is linked to, if any.
    public var authorLogin: String?
    public var authoredAt: Date?

    public var id: String {
        sha
    }

    /// The first line of the message.
    public var headline: String {
        message.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    }

    public var shortSHA: String {
        String(sha.prefix(7))
    }

    public init(sha: String, message: String, authorLogin: String? = nil, authoredAt: Date? = nil) {
        self.sha = sha
        self.message = message
        self.authorLogin = authorLogin
        self.authoredAt = authoredAt
    }
}

public enum PullRequestCommitsDecoder {
    public static func decode(_ data: Data) throws -> [PullRequestCommit] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let wires: [WireCommit]
        do {
            wires = try decoder.decode([WireCommit].self, from: data)
        } catch {
            throw GitHubDecodingError(message: "Could not decode pull request commits.")
        }
        return wires.map {
            PullRequestCommit(
                sha: $0.sha,
                message: $0.commit.message,
                authorLogin: $0.author?.login,
                authoredAt: $0.commit.author?.date
            )
        }
    }
}

private struct WireCommit: Decodable {
    struct Commit: Decodable {
        var message: String
        var author: WireSignature?
    }

    struct Account: Decodable {
        var login: String
    }

    var sha: String
    var commit: Commit
    var author: Account?
}

private struct WireSignature: Decodable {
    var date: Date?
}
