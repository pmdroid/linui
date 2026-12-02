import Foundation
import GitHubAPI
import LinearAPI
import LinUIAgent
import LinUICore
import SwiftUI

/// What a pull request window shows. `openWindow(value:)` restores it, so it
/// holds plain values only.
public struct PullRequestWindowRequest: Codable, Hashable, Sendable {
    public var owner: String
    public var repo: String
    public var number: Int
    /// The Linear issue the pull request is linked to, for Open in Linear.
    public var issueURL: URL?
    public var issueIdentifier: String?
    /// Load the fictional sample pull request instead of calling GitHub.
    public var usesSampleData: Bool

    public init(ref: PullRequestRef, issueURL: URL?, issueIdentifier: String?, usesSampleData: Bool) {
        owner = ref.owner
        repo = ref.repo
        number = ref.number
        self.issueURL = issueURL
        self.issueIdentifier = issueIdentifier
        self.usesSampleData = usesSampleData
    }

    public var ref: PullRequestRef {
        PullRequestRef(key: PullRequestKey(owner: owner, repo: repo, number: number))
    }

    var title: String {
        "\(owner)/\(repo)#\(number)"
    }
}

extension EnvironmentValues {
    /// True in the sample workspace, where pull requests load from
    /// `SamplePullRequest` instead of GitHub.
    @Entry var reviewsUseSampleData = false
}

/// The diff for one pull request in a window of its own, opened with Open in
/// Window from an inline review. It reads with the GitHub account from the
/// environment, and shows the connect prompt when there is none.
public struct PullRequestWindow: View {
    private let request: PullRequestWindowRequest
    @Environment(GitHubConnection.self) private var github: GitHubConnection?
    @Environment(AppInbox.self) private var inbox: AppInbox?

    public init(request: PullRequestWindowRequest) {
        self.request = request
    }

    public var body: some View {
        PullRequestReviewScreen(request: request, github: github, inbox: inbox)
    }
}

/// A pull request's diff and review inside the current window: the issue's
/// Review tab and the Reviews pane. Switching to another pull request
/// starts a fresh model; drafts and viewed marks are saved per pull request.
struct InlinePullRequestReview: View {
    var request: PullRequestWindowRequest
    /// The issue whose Review tab this is, sent with the Guide prompt.
    var linkedIssue: GuideLinkedIssue?
    @Environment(GitHubConnection.self) private var github: GitHubConnection?
    @Environment(AppInbox.self) private var inbox: AppInbox?

    var body: some View {
        PullRequestReviewScreen(
            request: request,
            github: github,
            inbox: inbox,
            isEmbedded: true,
            linkedIssue: linkedIssue
        )
        .id(request)
    }
}

/// The review model, draft composer and Guide for one pull request: the
/// sample pull request and its fixture Guide in the sample workspace, GitHub
/// and the agent from Settings › Agent otherwise.
///
/// Live Guides are read from and saved to `AppInbox.guideStore`, where the
/// inbox's Guide summaries keep theirs, so both show one Guide per push and
/// it survives a restart. They run on the agent backend `AppInbox` already
/// runs for inbox Guide summaries, when there is one for the current settings.
///
/// The review suggestion (PAS-3082) is stored next to the Guide in the same
/// store and made on the same backend. It fills in `composer` only; the
/// review bar's buttons are the only thing that submits.
struct PullRequestReviewSession {
    var model: PullRequestReviewModel
    var composer: PullRequestReviewComposer
    var guide: ReviewGuideModel
    var suggestion: ReviewSuggestionModel

    @MainActor
    init(
        request: PullRequestWindowRequest,
        github: GitHubConnection?,
        inbox: AppInbox? = nil,
        linkedIssue: GuideLinkedIssue? = nil
    ) {
        let submitter: any PullRequestReviewSubmitting
        var suggestionEngine = ReviewSuggestionEngine.agent()
        var loadContext: @Sendable (PullRequestRef, String?) async -> ReviewSuggestionContext = { _, _ in
            ReviewSuggestionContext()
        }
        if request.usesSampleData {
            model = PullRequestReviewModel(ref: request.ref) { try await SamplePullRequest.load($0) }
            submitter = SampleReviewSubmitter()
            guide = ReviewGuideModel(engine: .sample(), linkedIssue: linkedIssue)
            suggestionEngine = .sample()
        } else if let github {
            let transport = GitHubAuthorizedTransport(
                tokenStore: github.tokenStore,
                base: URLSessionTransport()
            )
            let client = PullRequestDiffClient(transport: transport)
            model = PullRequestReviewModel(ref: request.ref, client: client)
            submitter = PullRequestReviewClient(transport: transport)
            guide = ReviewGuideModel(
                engine: .agent(sharedBackend: { [weak inbox] settings in
                    inbox?.sharedAgentBackend(for: settings)
                }, runs: inbox?.agentRuns),
                linkedIssue: linkedIssue,
                store: inbox?.guideStore,
                // The Guide is made without commits when they don't load.
                loadCommits: { ref in await (try? client.commits(ref)) ?? [] }
            )
            suggestionEngine = .agent(sharedBackend: { [weak inbox] settings in
                inbox?.sharedAgentBackend(for: settings)
            }, runs: inbox?.agentRuns)
            // Commits that don't load are left out of the prompt. CI checks
            // come with the loaded diff (`PullRequestDiff.checks`).
            loadContext = { ref, _ in
                await ReviewSuggestionContext(commits: (try? client.commits(ref)) ?? [])
            }
        } else {
            // Previews only: the app always provides the connection.
            model = PullRequestReviewModel(ref: request.ref) { _ in throw PullRequestLoadError.notConnected }
            submitter = SampleReviewSubmitter()
            guide = ReviewGuideModel(engine: .agent(), linkedIssue: linkedIssue)
        }
        composer = PullRequestReviewComposer(ref: request.ref, submitter: submitter)
        suggestion = ReviewSuggestionModel(
            engine: suggestionEngine,
            composer: composer,
            linkedIssue: linkedIssue,
            store: inbox?.guideStore,
            marks: ReviewSuggestionApplyMarks(),
            loadContext: loadContext
        )
        // Inbox and menu bar rows show the stored suggestion's verdict.
        suggestion.onSaved = { [weak inbox] key in
            inbox?.guides?.suggestionSaved(for: key)
        }
    }
}

/// Owns the model, so it is created once per window or inline review with
/// the connection it reads through.
struct PullRequestReviewScreen: View {
    let request: PullRequestWindowRequest
    let github: GitHubConnection?
    /// True in the issue's Review tab and the Reviews pane: no window
    /// title, minimum size, or color scheme of its own.
    let isEmbedded: Bool
    @State private var model: PullRequestReviewModel
    /// Pending review drafts. They are saved per pull request, so a reopened
    /// review, or a restarted app, picks them up again.
    @State private var composer: PullRequestReviewComposer
    @State private var guide: ReviewGuideModel
    @State private var suggestion: ReviewSuggestionModel

    /// - Parameter inbox: the app's inbox, whose Guide store and agent
    ///   backend the Guide shares. Nil in previews.
    init(
        request: PullRequestWindowRequest,
        github: GitHubConnection?,
        inbox: AppInbox? = nil,
        isEmbedded: Bool = false,
        linkedIssue: GuideLinkedIssue? = nil
    ) {
        self.request = request
        self.github = github
        self.isEmbedded = isEmbedded
        let session = PullRequestReviewSession(
            request: request,
            github: github,
            inbox: inbox,
            linkedIssue: linkedIssue
        )
        _model = State(initialValue: session.model)
        _composer = State(initialValue: session.composer)
        _guide = State(initialValue: session.guide)
        _suggestion = State(initialValue: session.suggestion)
    }

    var body: some View {
        if isEmbedded {
            pane
        } else {
            windowed(pane)
        }
    }

    private var pane: some View {
        PullRequestDiffPane(
            model: model,
            composer: composer,
            guide: guide,
            suggestion: suggestion,
            isSample: request.usesSampleData,
            github: request.usesSampleData ? nil : github,
            issueURL: request.issueURL,
            issueIdentifier: request.issueIdentifier,
            isEmbedded: isEmbedded,
            windowRequest: isEmbedded ? request : nil
        )
        .task {
            await model.load()
        }
        .onDisappear {
            guide.cancel()
            suggestion.cancel()
        }
        // Connecting GitHub from the prompt loads the pull request.
        .onChange(of: github?.account) { (_: GitHubAccount?, account: GitHubAccount?) in
            guard account != nil, case let .failed(error) = model.phase, error.needsGitHubConnection else {
                return
            }
            Task {
                await model.load()
            }
        }
    }

    private func windowed(_ content: some View) -> some View {
        content
            .navigationTitle(model.diff?.metadata.title ?? request.title)
        #if os(macOS)
            .navigationSubtitle(request.title)
            .frame(minWidth: 900, minHeight: 560)
        #endif
    }
}

/// Opens an inline review in a window of its own, for a bigger diff. The
/// Mac only; the inline review is the default everywhere.
struct OpenPullRequestWindowButton: View {
    var request: PullRequestWindowRequest

    #if os(macOS)
        @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        #if os(macOS)
            Button {
                openWindow(value: request)
            } label: {
                Label("Open in Window", systemImage: "macwindow.badge.plus")
            }
            .help("Open \(request.title) in a window of its own")
        #else
            EmptyView()
        #endif
    }
}
