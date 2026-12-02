import GitHubAPI
import LinearAPI
import LinUICore
import SwiftUI

struct IssueAgentPullRequest: View {
    var attachment: IssueAttachment
    var open: () -> Void

    @Environment(GitHubConnection.self) private var github: GitHubConnection?
    @Environment(\.reviewsUseSampleData) private var sample
    @State private var metadata: PullRequestMetadata?
    @State private var checks: PullRequestChecks?

    private var ref: PullRequestRef? {
        attachment.pullRequest.flatMap(PullRequestRef.init(linked:))
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                title
                Spacer()
                actions
            }
            VStack(alignment: .leading, spacing: 8) {
                title
                actions
            }
        }
        .issueAgentCard()
        .task(id: github?.account) {
            await load()
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(metadata?.title ?? attachment.title, systemImage: "arrow.triangle.pull")
                .font(.callout.weight(.semibold))
            HStack(spacing: 8) {
                if let pullRequest = attachment.pullRequest {
                    Text(pullRequest.reference).foregroundStyle(.secondary)
                }
                if let metadata {
                    Text("+\(metadata.additions)").foregroundStyle(LinUITheme.tint(.green))
                    Text("−\(metadata.deletions)").foregroundStyle(LinUITheme.tint(.red))
                }
            }
            .font(.caption.monospaced())
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if let checks {
                Label(checks.label, systemImage: "circle.fill")
                    .font(.caption)
                    .foregroundStyle(checkTint(checks.state))
            }
            Button("Open review", action: open)
                .buttonStyle(.borderedProminent)
                .tint(LinUITheme.accent)
        }
    }

    private func checkTint(_ state: PullRequestChecks.State) -> Color {
        switch state {
        case .passing: LinUITheme.tint(.green)
        case .pending: LinUITheme.tint(.orange)
        case .failing: LinUITheme.tint(.red)
        }
    }

    private func load() async {
        guard let ref else { return }
        if sample {
            let snapshot = try? await SamplePullRequest.load(ref)
            metadata = snapshot?.metadata
            checks = snapshot?.checks
        } else if let github, github.account != nil {
            let transport = GitHubAuthorizedTransport(
                tokenStore: github.tokenStore,
                base: URLSessionTransport()
            )
            let client = PullRequestDiffClient(transport: transport)
            if let summary = try? await client.summary(ref), !Task.isCancelled {
                metadata = summary.metadata
                checks = summary.checks
            }
        }
    }

    static func attachment(session: LinearAgentSession, issue: IssueDetail? = nil) -> IssueAttachment? {
        let linked = issue?.attachments.filter { $0.pullRequest != nil } ?? []
        guard let link = session.externalLinks.first(where: { PullRequestKey(url: $0.url) != nil }),
              let key = PullRequestKey(url: link.url)
        else {
            return linked.first
        }
        return linked.first { $0.pullRequest.flatMap(PullRequestRef.init(linked:))?.key == key }
            ?? IssueAttachment(
                id: link.url.absoluteString,
                title: link.title,
                subtitle: nil,
                url: key.url,
                sourceType: LinkedPullRequest.githubSourceType
            )
    }
}
