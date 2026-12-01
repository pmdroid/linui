import LinUICore

/// The pull requests an issue's Review tab can show inline, one at a time.
///
/// Every linked pull request is listed, in the issue's order. Only the ones
/// with a GitHub repository (`ref`) can load a diff; the rest show their
/// card and a link to GitHub.
public struct LinkedReviewChoices: Equatable, Sendable {
    public struct Choice: Equatable, Sendable, Identifiable {
        public var pullRequest: LinkedPullRequest
        /// Nil when the attachment names no GitHub repository.
        public var ref: PullRequestRef?

        public var id: String {
            pullRequest.id
        }
    }

    public var choices: [Choice]

    public init(_ linked: [LinkedPullRequest]) {
        choices = linked.map { Choice(pullRequest: $0, ref: PullRequestRef(linked: $0)) }
    }

    /// True when the tab needs a switcher.
    public var hasSeveral: Bool {
        choices.count > 1
    }

    /// The choice to show. A pick that is still linked wins. Without one the
    /// tab opens the first pull request still under review (open or draft)
    /// that can load a diff, then any that can load, then the first.
    public func selected(_ id: Choice.ID?) -> Choice? {
        if let id, let picked = choices.first(where: { $0.id == id }) {
            return picked
        }
        let loadable = choices.filter { $0.ref != nil }
        return loadable.first { $0.pullRequest.status == .open || $0.pullRequest.status == .draft }
            ?? loadable.first
            ?? choices.first
    }
}
