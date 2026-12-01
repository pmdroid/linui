import Foundation

public extension PullRequestURLParser {
    /// The GitHub pull requests among an issue's attachment URLs, in order,
    /// each once. Linear stores a linked PR as
    /// `https://github.com/{owner}/{repo}/pull/{number}`; other links are
    /// skipped.
    static func pullRequests(in urls: [URL]) -> [PullRequestRef] {
        var seen = Set<PullRequestRef>()
        return urls.compactMap(parse).filter { seen.insert($0).inserted }
    }
}
