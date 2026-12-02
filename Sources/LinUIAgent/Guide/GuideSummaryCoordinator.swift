import Foundation
import GitHubAPI
import LinUICore
import Observation

/// One line from a pull request's Guide under each inbox row about that pull
/// request: a GitHub pull request on the row, or one linked to the row's issue.
///
/// After every poll it asks the source for each pull request's head commit
/// (at most once per `headCheckInterval`) and reads the Guide stored for
/// that commit. Only when none is stored, and the row is unread, does it
/// make one through `GuideGenerator` and store it under the head. Each head gets one try per
/// launch, so a poll never prompts the agent again for a commit it already
/// has a Guide for (or already failed on).
///
/// It is quiet: while the agent is off, or without a Guide, a row has no
/// line and nothing is reported. A new head hides the old line until its own
/// Guide exists. The line is `Guide.oneLineSummary`, never the sections. It
/// only reads.
///
/// The same pass reads the review suggestion stored for that head
/// (PAS-3082) and gives the rows a verdict badge. It never asks for a
/// suggestion: those are made in the Review pane. No badge while the agent
/// is off, without a suggestion for the current head, or on rows that
/// aren't about a pull request.
@MainActor
@Observable
public final class GuideSummaryCoordinator {
    /// The line per inbox row. Empty while the agent is off.
    public private(set) var summaries: [InboxItem.ID: String] = [:]
    /// The cached review suggestion's verdict per inbox row. Empty while
    /// the agent is off.
    public private(set) var badges: [InboxItem.ID: ReviewSuggestionBadge] = [:]

    /// Cached issue detail, to find the pull requests linked to a row's
    /// issue. Nothing is fetched just for this.
    @ObservationIgnored public var windowIssueDetails: (@MainActor (String) -> IssueDetail?)?
    @ObservationIgnored public var issueDetails: @MainActor (String) -> IssueDetail? = { _ in nil }

    @ObservationIgnored private let inbox: InboxController
    @ObservationIgnored private let store: any GuideStore
    @ObservationIgnored private let suggestionStore: (any ReviewSuggestionStore)?
    @ObservationIgnored private var source: (any PullRequestGuideSource)?
    @ObservationIgnored private var generator: GuideGenerator?
    @ObservationIgnored private let headCheckInterval: TimeInterval
    @ObservationIgnored private let generationsPerRun: Int
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var heads: [PullRequestKey: HeadCheck] = [:]
    /// Heads a Guide was made for or tried for, so each is prompted once.
    @ObservationIgnored private var attempted: Set<GuideCacheKey> = []
    @ObservationIgnored private var run: Task<Void, Never>?
    @ObservationIgnored private var runAgain = false
    @ObservationIgnored private var generation = 0

    /// - Parameters:
    ///   - headCheckInterval: how long a pull request's head commit is
    ///     trusted before the next poll asks GitHub again.
    ///   - generationsPerRun: new Guides one evaluation may ask for; later
    ///     polls make the rest, newest rows first.
    public init(
        inbox: InboxController,
        store: any GuideStore,
        suggestionStore: (any ReviewSuggestionStore)? = nil,
        source: (any PullRequestGuideSource)? = nil,
        generator: GuideGenerator? = nil,
        headCheckInterval: TimeInterval = 600,
        generationsPerRun: Int = 2,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.inbox = inbox
        self.store = store
        self.suggestionStore = suggestionStore
        self.source = source
        self.generator = generator
        self.headCheckInterval = headCheckInterval
        self.generationsPerRun = max(0, generationsPerRun)
        self.now = now
    }

    /// True while Settings › Agent allows the agent and a source is set.
    /// Off, no row shows a line and nothing is asked of GitHub.
    public var isEnabled: Bool {
        source != nil && generator?.isAgentOn == true
    }

    public func summary(for id: InboxItem.ID) -> String? {
        summaries[id]
    }

    public func badge(for id: InboxItem.ID) -> ReviewSuggestionBadge? {
        badges[id]
    }

    /// After a Settings › Agent change. Nil, or settings that keep the agent
    /// off, clear every line.
    public func setGenerator(_ newGenerator: GuideGenerator?) {
        generator = newGenerator
        restart()
    }

    public func setSource(_ newSource: (any PullRequestGuideSource)?) {
        source = newSource
        heads = [:]
        restart()
    }

    /// Call after every poll.
    public func inboxDidChange() {
        guard isEnabled else {
            clear()
            return
        }
        let current = Set(inbox.items.map(\.id))
        if summaries.keys.contains(where: { !current.contains($0) }) {
            summaries = summaries.filter { current.contains($0.key) }
        }
        if badges.keys.contains(where: { !current.contains($0) }) {
            badges = badges.filter { current.contains($0.key) }
        }
        guard run == nil else {
            runAgain = true
            return
        }
        start()
    }

    /// After the Review pane stored a review suggestion under `key`. The
    /// pane just loaded that head, so it counts as the current one, and the
    /// rows about the pull request get the suggestion's badge.
    public func suggestionSaved(for key: ReviewSuggestionCacheKey) {
        heads[key.pullRequest] = HeadCheck(sha: key.headSHA, checkedAt: now())
        inboxDidChange()
    }

    /// Waits for the running evaluation and any it queued. For tests.
    public func waitUntilIdle() async {
        while let run {
            await run.value
        }
    }

    public func shutdown() {
        source = nil
        generator = nil
        restart()
    }

    private func restart() {
        generation += 1
        run?.cancel()
        run = nil
        runAgain = false
        attempted = []
        clear()
        inboxDidChange()
    }

    private func clear() {
        if !summaries.isEmpty {
            summaries = [:]
        }
        if !badges.isEmpty {
            badges = [:]
        }
    }

    private func start() {
        guard let source, let generator, generator.isAgentOn else {
            return
        }
        let generation = generation
        run = Task {
            await evaluate(source: source, generator: generator, generation: generation)
            guard generation == self.generation else {
                return
            }
            run = nil
            if runAgain {
                runAgain = false
                start()
            }
        }
    }

    // MARK: Evaluating

    private func evaluate(
        source: any PullRequestGuideSource,
        generator: GuideGenerator,
        generation: Int
    ) async {
        var generations = generationsPerRun
        for target in targets() {
            guard generation == self.generation, !Task.isCancelled else {
                return
            }
            let mayGenerate = target.wantsGuide && generations > 0
            let outcome = await summary(
                for: target,
                source: source,
                generator: generator,
                mayGenerate: mayGenerate
            )
            guard generation == self.generation else {
                return
            }
            switch outcome {
            case let .found(line, badge):
                for id in target.itemIDs {
                    if summaries[id] != line {
                        summaries[id] = line
                    }
                    if badges[id] != badge {
                        badges[id] = badge
                    }
                }
            case .unchanged:
                break
            }
            if target.didGenerate {
                generations -= 1
            }
        }
    }

    private func summary(
        for target: Target,
        source: any PullRequestGuideSource,
        generator: GuideGenerator,
        mayGenerate: Bool
    ) async -> Outcome {
        guard let head = await head(of: target.ref, source: source) else {
            return .unchanged
        }
        let key = GuideCacheKey(pullRequest: target.ref.key, headSHA: head)
        let badge = await suggestionStore?.suggestion(for: ReviewSuggestionCacheKey(
            pullRequest: target.ref.key,
            headSHA: head
        ))?
            .suggestion.badge
        if let guide = await store.guide(for: key) {
            return .found(line: guide.oneLineSummary, badge: badge)
        }
        guard mayGenerate, attempted.insert(key).inserted else {
            return .found(line: nil, badge: badge)
        }
        target.didGenerate = true
        guard let input = try? await source.guideInput(for: target.ref, issue: target.issue),
              case let .ready(guide) = await generator.generate(input)
        else {
            return .found(line: nil, badge: badge)
        }
        // The head may have moved while the diff loaded: keep the Guide
        // under the commit it was made from, and show it only if that's
        // still the head.
        let made = input.diff.metadata.headSHA.map {
            GuideCacheKey(pullRequest: target.ref.key, headSHA: $0)
        } ?? key
        attempted.insert(made)
        await store.save(guide, for: made)
        guard made == key else {
            return .found(line: nil, badge: badge)
        }
        return .found(line: guide.oneLineSummary, badge: badge)
    }

    /// The head commit, from the last check while it is recent. Nil when
    /// GitHub can't say, and the row keeps what it shows.
    private func head(of ref: PullRequestRef, source: any PullRequestGuideSource) async -> String? {
        if let check = heads[ref.key], now().timeIntervalSince(check.checkedAt) < headCheckInterval {
            return check.sha
        }
        guard let sha = try? await source.headSHA(of: ref), !sha.isEmpty else {
            return nil
        }
        heads[ref.key] = HeadCheck(sha: sha, checkedAt: now())
        return sha
    }

    /// Visible rows grouped by pull request, newest row first. Rows without
    /// a pull request lose any line they had.
    private func targets() -> [Target] {
        var byKey: [PullRequestKey: Target] = [:]
        var order: [PullRequestKey] = []
        var orphaned: [InboxItem.ID] = []
        for item in inbox.visibleItems.sorted(by: { $0.createdAt > $1.createdAt }) {
            let issue = item.issueID.flatMap { windowIssueDetails?($0) ?? issueDetails($0) }
            guard let ref = PullRequestRef(inboxItem: item, issue: issue) else {
                orphaned.append(item.id)
                continue
            }
            if let target = byKey[ref.key] {
                target.add(item)
            } else {
                byKey[ref.key] = Target(ref: ref, item: item, issue: issue.map { GuideLinkedIssue($0) })
                order.append(ref.key)
            }
        }
        for id in orphaned {
            if summaries[id] != nil {
                summaries[id] = nil
            }
            if badges[id] != nil {
                badges[id] = nil
            }
        }
        return order.compactMap { byKey[$0] }
    }

    private struct HeadCheck {
        var sha: String
        var checkedAt: Date
    }

    private enum Outcome {
        /// What is stored for the current head: the Guide's line and the
        /// suggestion's badge, nil where there is none.
        case found(line: String?, badge: ReviewSuggestionBadge?)
        /// The head couldn't be checked: the row keeps what it shows.
        case unchanged
    }

    /// One pull request and the rows about it.
    private final class Target {
        let ref: PullRequestRef
        let issue: GuideLinkedIssue?
        private(set) var itemIDs: [InboxItem.ID]
        /// An unread row wants a Guide made; read rows only show a stored one.
        private(set) var wantsGuide: Bool
        var didGenerate = false

        init(ref: PullRequestRef, item: InboxItem, issue: GuideLinkedIssue?) {
            self.ref = ref
            self.issue = issue
            itemIDs = [item.id]
            wantsGuide = item.isUnread
        }

        func add(_ item: InboxItem) {
            itemIDs.append(item.id)
            wantsGuide = wantsGuide || item.isUnread
        }
    }
}
