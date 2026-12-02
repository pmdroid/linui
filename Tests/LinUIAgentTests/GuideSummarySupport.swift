import Foundation
import GitHubAPI
import LinearAPI
@testable import LinUIAgent
import LinUICore
import Testing

private let guideSummaryEpoch = Date(timeIntervalSince1970: 1_800_000_000)

/// pmdroid/linui#7's head commit in `github-pr7-pull.json`.
let pullRequest7Head = "afffedb0ae5465f26a83ecf7908225f602fd321f"

/// Serves pmdroid/linui#7 (the recorded fixture) at a head the test sets,
/// and counts what GitHub would have been asked.
actor FakeGuideSource: PullRequestGuideSource {
    private(set) var head: String
    private(set) var headChecks = 0
    private(set) var inputLoads = 0
    private var headFails = false
    private let input: GuideInput

    init(head: String = pullRequest7Head) throws {
        self.head = head
        input = try GuideFixtures.pullRequest7Input()
    }

    func setHead(_ sha: String) {
        head = sha
    }

    func setHeadFails(_ fails: Bool) {
        headFails = fails
    }

    func headSHA(of _: PullRequestRef) throws -> String? {
        headChecks += 1
        if headFails {
            throw PullRequestLoadError.network("offline")
        }
        return head
    }

    func guideInput(for _: PullRequestRef, issue: GuideLinkedIssue?) -> GuideInput {
        inputLoads += 1
        var loaded = input
        loaded.diff.metadata.headSHA = head
        loaded.issue = issue
        return loaded
    }
}

/// The agent's reply, which a test can change between evaluations.
final class GuideReply: @unchecked Sendable {
    private let lock = NSLock()
    private var text: String

    init(_ text: String) {
        self.text = text
    }

    var current: String {
        get { lock.withLock { text } }
        set { lock.withLock { text = newValue } }
    }
}

enum GuideSummaryFixtures {
    /// The fixture inbox: an issue row on PAS-3036, whose issue links
    /// pmdroid/linui#7; a Linear `PullRequestNotification`, which carries
    /// only an opaque id; and a row on an issue without a pull request.
    static func items(read: Bool = false) throws -> [InboxItem] {
        try InboxNotificationsDecoder.decode(agentFixture("inbox-pr7.json")).items.map { item in
            var item = item
            if read {
                item.readAt = item.createdAt
            }
            return item
        }
    }

    static let pullRequestRowID = "n-pr7-review"
    static let opaquePullRequestRowID = "n-review-opaque"
    static let plainRowID = "n-plain"

    /// PAS-3036 as the cached issue detail has it: one GitHub attachment.
    static func issue() throws -> IssueDetail {
        try IssueDetail(
            id: "issue-pas-3036",
            identifier: "PAS-3036",
            title: "Optional push relay for iOS notifications",
            url: #require(URL(string: "https://linear.app/kyku/issue/PAS-3036")),
            descriptionText: "Linear has no per-user inbox webhook, so iOS push needs a relay.",
            priorityLabel: nil,
            dueDate: nil,
            stateName: "In Review",
            stateType: "started",
            stateColor: "#F2C94C",
            assignee: nil,
            labels: [],
            projectName: "LinUI",
            teamKey: "PAS",
            comments: [],
            attachments: [
                IssueAttachment(
                    id: "attachment-pr7",
                    title: "Optional push relay for iOS notifications",
                    subtitle: nil,
                    url: #require(URL(string: "https://github.com/pmdroid/linui/pull/7")),
                    sourceType: "github",
                    metadata: IssueAttachment.Metadata(number: 7, status: "open", repository: "pmdroid/linui")
                ),
            ]
        )
    }

    static let pullRequest7 = PullRequestKey(owner: "pmdroid", repo: "linui", number: 7)

    /// The validated Guide for pmdroid/linui#7, as a generation stores it.
    static func guide() async throws -> Guide {
        let backend = try FakeBackend { [reply = GuideFixtures.text("guide-pr7.json")] _ in reply }
        let result = try await GuideGenerator(settings: GuideFixtures.activeSettings, backend: backend)
            .generate(GuideFixtures.pullRequest7Input())
        guard case let .ready(guide) = result else {
            throw GuideTestError.notReady("\(result)")
        }
        return guide
    }
}

enum GuideTestError: Error {
    case notReady(String)
}

/// An inbox from `inbox-pr7.json`, a Guide store, the fake source and an
/// agent answering with `reply`, wired to a `GuideSummaryCoordinator`.
@MainActor
struct GuideSummaryHarness {
    let backend: FakeBackend
    let source: FakeGuideSource
    let store: any GuideStore
    let inbox: InboxController
    let guides: GuideSummaryCoordinator
    let reply: GuideReply

    init(
        settings: AgentSettings = GuideFixtures.activeSettings,
        store: any GuideStore = InMemoryGuideStore(),
        suggestionStore: (any ReviewSuggestionStore)? = nil,
        items: [InboxItem]? = nil,
        headCheckInterval: TimeInterval = 600
    ) throws {
        let reply = try GuideReply(GuideFixtures.text("guide-pr7.json"))
        let backend = FakeBackend { _ in reply.current }
        let source = try FakeGuideSource()
        let inbox = try InboxController(
            items: items ?? GuideSummaryFixtures.items(),
            actions: SampleInbox(),
            now: { guideSummaryEpoch }
        )
        let guides = GuideSummaryCoordinator(
            inbox: inbox,
            store: store,
            suggestionStore: suggestionStore,
            source: source,
            generator: GuideGenerator(settings: settings, backend: backend),
            headCheckInterval: headCheckInterval,
            now: { guideSummaryEpoch }
        )
        let issue = try GuideSummaryFixtures.issue()
        guides.issueDetails = { id in
            id == issue.id ? issue : nil
        }
        self.backend = backend
        self.source = source
        self.store = store
        self.inbox = inbox
        self.guides = guides
        self.reply = reply
    }

    /// One evaluation, as after a poll.
    func evaluate() async {
        guides.inboxDidChange()
        await guides.waitUntilIdle()
    }

    var pullRequestLine: String? {
        guides.summary(for: GuideSummaryFixtures.pullRequestRowID)
    }
}
