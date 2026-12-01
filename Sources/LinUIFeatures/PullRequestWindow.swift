import Foundation
import GitHubAPI
import LinearAPI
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

/// The diff for one pull request: a window of its own on macOS, a sheet on
/// iOS. It reads with the GitHub account from the environment, and shows
/// the connect prompt when there is none.
public struct PullRequestWindow: View {
    private let request: PullRequestWindowRequest
    @Environment(GitHubConnection.self) private var github: GitHubConnection?

    public init(request: PullRequestWindowRequest) {
        self.request = request
    }

    public var body: some View {
        PullRequestReviewScreen(request: request, github: github)
    }
}

/// Owns the model, so it is created once per window with the connection it
/// reads through.
private struct PullRequestReviewScreen: View {
    let request: PullRequestWindowRequest
    let github: GitHubConnection?
    @State private var model: PullRequestReviewModel
    /// Pending review drafts. They are saved per pull request, so a reopened
    /// window, or a restarted app, picks them up again.
    @State private var composer: PullRequestReviewComposer

    init(request: PullRequestWindowRequest, github: GitHubConnection?) {
        self.request = request
        self.github = github
        let model: PullRequestReviewModel
        let submitter: any PullRequestReviewSubmitting
        if request.usesSampleData {
            model = PullRequestReviewModel(ref: request.ref) { try await SamplePullRequest.load($0) }
            submitter = SampleReviewSubmitter()
        } else if let github {
            let transport = GitHubAuthorizedTransport(
                tokenStore: github.tokenStore,
                base: URLSessionTransport()
            )
            model = PullRequestReviewModel(
                ref: request.ref,
                client: PullRequestDiffClient(transport: transport)
            )
            submitter = PullRequestReviewClient(transport: transport)
        } else {
            // Previews only: the app always provides the connection.
            model = PullRequestReviewModel(ref: request.ref) { _ in throw PullRequestLoadError.notConnected }
            submitter = SampleReviewSubmitter()
        }
        _model = State(initialValue: model)
        _composer = State(initialValue: PullRequestReviewComposer(ref: request.ref, submitter: submitter))
    }

    var body: some View {
        PullRequestDiffPane(
            model: model,
            composer: composer,
            isSample: request.usesSampleData,
            github: request.usesSampleData ? nil : github,
            issueURL: request.issueURL,
            issueIdentifier: request.issueIdentifier
        )
        .navigationTitle(model.diff?.metadata.title ?? request.title)
        .preferredColorScheme(.dark)
        .task {
            await model.load()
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
        #if os(macOS)
        .navigationSubtitle(request.title)
        .frame(minWidth: 900, minHeight: 560)
        #endif
    }
}

/// Opens a pull request's diff: in its own window on macOS, in a sheet on
/// iOS.
struct ReviewChangesButton: View {
    var request: PullRequestWindowRequest

    #if os(macOS)
        @Environment(\.openWindow) private var openWindow
    #else
        @State private var isPresented = false
    #endif

    var body: some View {
        Button {
            #if os(macOS)
                openWindow(value: request)
            #else
                isPresented = true
            #endif
        } label: {
            Label("Review changes", systemImage: "doc.text.magnifyingglass")
        }
        .help("Show the files changed in \(request.title) with their review comments")
        #if os(iOS)
            .sheet(isPresented: $isPresented) {
                NavigationStack {
                    PullRequestWindow(request: request)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") {
                                    isPresented = false
                                }
                            }
                        }
                }
            }
        #endif
    }
}
