import Foundation

public struct PullRequestRef: Equatable, Sendable, Hashable {
    public var owner: String
    public var repo: String
    public var number: Int
    public var url: URL

    public init(owner: String, repo: String, number: Int, url: URL) {
        self.owner = owner
        self.repo = repo
        self.number = number
        self.url = url
    }

    public var pullsPath: String {
        "/repos/\(owner)/\(repo)/pulls/\(number)"
    }
}

public enum PullRequestURLParser {
    public static func parse(_ string: String) -> PullRequestRef? {
        guard let url = URL(string: string) else {
            return nil
        }
        return parse(url)
    }

    public static func parse(_ url: URL) -> PullRequestRef? {
        guard let host = url.host?.lowercased(), host == "github.com" || host == "www.github.com" else {
            return nil
        }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 4, parts[2] == "pull" else {
            return nil
        }
        let numberToken = parts[3].split(separator: ".").first.map(String.init) ?? parts[3]
        guard let number = Int(numberToken), number > 0 else {
            return nil
        }
        let owner = parts[0]
        let repo = parts[1]
        guard let canonical = URL(string: "https://github.com/\(owner)/\(repo)/pull/\(number)") else {
            return nil
        }
        return PullRequestRef(owner: owner, repo: repo, number: number, url: canonical)
    }
}

public struct PullRequestFile: Equatable, Sendable, Identifiable {
    public var filename: String
    public var status: String
    public var additions: Int
    public var deletions: Int
    public var patch: String?

    public var id: String {
        filename
    }

    public init(
        filename: String,
        status: String,
        additions: Int,
        deletions: Int,
        patch: String?
    ) {
        self.filename = filename
        self.status = status
        self.additions = additions
        self.deletions = deletions
        self.patch = patch
    }
}

public struct GitHubDecodingError: Error, Equatable, Sendable {
    public var message: String

    public init(message: String) {
        self.message = message
    }
}

public enum GitHubEndpoint {
    public static let apiBase = githubStaticURL("https://api.github.com")
    public static let jsonAccept = "application/vnd.github+json"
    public static let diffAccept = "application/vnd.github.diff"
}

public enum PullRequestFilesDecoder {
    public static func decode(_ data: Data) throws -> [PullRequestFile] {
        let wires: [WireFile]
        do {
            wires = try JSONDecoder().decode([WireFile].self, from: data)
        } catch {
            throw GitHubDecodingError(message: "Could not decode pull request files.")
        }
        return wires.map {
            PullRequestFile(
                filename: $0.filename,
                status: $0.status,
                additions: $0.additions,
                deletions: $0.deletions,
                patch: $0.patch
            )
        }
    }
}

private struct WireFile: Decodable {
    var filename: String
    var status: String
    var additions: Int
    var deletions: Int
    var patch: String?
}

private func githubStaticURL(_ string: String) -> URL {
    guard let url = URL(string: string) else {
        preconditionFailure("Invalid static URL \(string)")
    }
    return url
}
