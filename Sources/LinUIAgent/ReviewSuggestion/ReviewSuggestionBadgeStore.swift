import GitHubAPI
import LinUICore
import Observation

@MainActor
@Observable
public final class ReviewSuggestionBadgeStore {
    public private(set) var badges: [InboxItem.ID: ReviewSuggestionBadge] = [:]
    public var windowIssueDetails: ((String) -> IssueDetail?)?
    private let inbox: InboxController
    private let store: any ReviewSuggestionStore
    private let issueDetails: (String) -> IssueDetail?
    private let head: @Sendable (PullRequestRef) async -> String?
    @ObservationIgnored private var refresh: Task<Void, Never>?

    public init(
        inbox: InboxController,
        store: any ReviewSuggestionStore,
        issueDetails: @escaping (String) -> IssueDetail?,
        head: @escaping @Sendable (PullRequestRef) async -> String?
    ) {
        self.inbox = inbox
        self.store = store
        self.issueDetails = issueDetails
        self.head = head
    }

    public func badge(for id: InboxItem.ID) -> ReviewSuggestionBadge? {
        badges[id]
    }

    public func inboxDidChange() {
        refresh?.cancel()
        refresh = Task {
            var next: [InboxItem.ID: ReviewSuggestionBadge] = [:]
            var byRequest: [PullRequestKey: ReviewSuggestionBadge] = [:]
            var checked: Set<PullRequestKey> = []
            for item in inbox.visibleItems {
                guard !Task.isCancelled else { return }
                let issue = item.issueID.flatMap { windowIssueDetails?($0) ?? issueDetails($0) }
                guard let ref = PullRequestRef(inboxItem: item, issue: issue) else { continue }
                if checked.insert(ref.key).inserted, let sha = await head(ref),
                   let entry = await store.suggestion(for: ReviewSuggestionCacheKey(
                       pullRequest: ref.key,
                       headSHA: sha
                   ))
                {
                    byRequest[ref.key] = entry.suggestion.badge
                }
                next[item.id] = byRequest[ref.key]
            }
            if !Task.isCancelled {
                badges = next
            }
        }
    }

    public func suggestionSaved(for _: ReviewSuggestionCacheKey) {
        inboxDidChange()
    }

    public func shutdown() {
        refresh?.cancel()
        refresh = nil
        badges = [:]
    }
}
