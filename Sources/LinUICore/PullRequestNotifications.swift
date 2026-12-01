import Foundation

public extension InboxItem {
    /// True when the detail column should open the pull request instead of
    /// the message and issue tabs: every Linear `PullRequestNotification`
    /// (review requests, comments, approvals, requested changes, mentions,
    /// merges) and a review request on an issue (`issueReviewRequested`).
    /// Other issue notifications keep the issue layout.
    var opensPullRequest: Bool {
        category == .pullRequest || kind == .reviewRequested
    }

    /// The message, shortened to one line for the pull request banner. Nil
    /// when the notification has no body.
    var bannerQuote: String? {
        let text = snippet
            .split(whereSeparator: \.isNewline)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            return nil
        }
        guard text.count > Self.bannerQuoteLength else {
            return text
        }
        return text.prefix(Self.bannerQuoteLength - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Characters of the message the banner quotes before cutting it.
    static let bannerQuoteLength = 140
}
