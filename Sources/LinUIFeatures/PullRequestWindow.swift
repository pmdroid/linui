import Foundation
import GitHubAPI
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

    public init(ref: PullRequestRef, issue: IssueDetail?, usesSampleData: Bool) {
        owner = ref.owner
        repo = ref.repo
        number = ref.number
        issueURL = issue?.url
        issueIdentifier = issue?.identifier
        self.usesSampleData = usesSampleData
    }

    public var ref: PullRequestRef {
        PullRequestURLParser.parse("https://github.com/\(owner)/\(repo)/pull/\(number)")
            ?? SamplePullRequest.ref
    }

    var title: String {
        "\(owner)/\(repo)#\(number)"
    }
}

/// Where the diff pane gets a GitHub token.
///
/// GitHub sign-in (PAS-3028) isn't in the app yet. Until it is, public
/// repositories load anonymously, and a developer can set
/// `LINUI_GITHUB_TOKEN` in the scheme's environment to read private ones.
public enum GitHubTokenSource {
    public static let environmentKey = "LINUI_GITHUB_TOKEN"

    public static let environment: PullRequestDiffClient.TokenProvider = {
        ProcessInfo.processInfo.environment[environmentKey]
    }
}

extension EnvironmentValues {
    /// True in the sample workspace, where pull requests load from
    /// `SamplePullRequest` instead of GitHub.
    @Entry var reviewsUseSampleData = false
}

/// The window for one pull request: owns the model and starts the load.
public struct PullRequestWindow: View {
    private let request: PullRequestWindowRequest
    @State private var model: PullRequestReviewModel

    public init(
        request: PullRequestWindowRequest,
        token: @escaping PullRequestDiffClient.TokenProvider = GitHubTokenSource.environment
    ) {
        self.request = request
        let model = if request.usesSampleData {
            PullRequestReviewModel(ref: request.ref) { try await SamplePullRequest.load($0) }
        } else {
            PullRequestReviewModel(ref: request.ref, client: PullRequestDiffClient(token: token))
        }
        _model = State(initialValue: model)
    }

    public var body: some View {
        PullRequestDiffPane(
            model: model,
            issueURL: request.issueURL,
            issueIdentifier: request.issueIdentifier
        )
        .navigationTitle(model.diff?.metadata.title ?? request.title)
        .preferredColorScheme(.dark)
        .frame(minWidth: 900, minHeight: 560)
        .task {
            await model.load()
        }
        #if os(macOS)
        .navigationSubtitle(request.title)
        #endif
    }
}

/// The linked pull requests on an issue, each with a button that opens the
/// diff window.
struct LinkedPullRequestsSection: View {
    var detail: IssueDetail

    @Environment(\.openWindow) private var openWindow
    @Environment(\.reviewsUseSampleData) private var usesSampleData

    var body: some View {
        let refs = PullRequestURLParser.pullRequests(in: detail.attachments.map(\.url))
        if !refs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Pull requests")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(refs, id: \.self) { ref in
                    row(ref)
                }
            }
        }
    }

    private func row(_ ref: PullRequestRef) -> some View {
        let attachment = detail.attachments.first { PullRequestURLParser.parse($0.url) == ref }
        return HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.pull")
                .foregroundStyle(LinUITheme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(attachment?.title ?? "Pull request")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text("\(ref.owner)/\(ref.repo)#\(ref.number)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Review changes") {
                openWindow(value: PullRequestWindowRequest(
                    ref: ref,
                    issue: detail,
                    usesSampleData: usesSampleData
                ))
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LinUITheme.card))
    }
}
