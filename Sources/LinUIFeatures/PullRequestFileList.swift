import GitHubAPI
import LinUIAgent
import SwiftUI

/// Title, state, branches, totals and the submitted reviews.
struct PullRequestSummaryBar: View {
    var diff: PullRequestDiff
    var viewedCount: Int
    var issueIdentifier: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(diff.metadata.state.label)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(stateColor.opacity(0.25)))
                    .foregroundStyle(stateColor)
                Text(diff.metadata.title)
                    .font(.headline)
                    .lineLimit(1)
                    .textSelection(.enabled)
                Text("#\(diff.metadata.number)")
                    .foregroundStyle(.secondary)
                Spacer()
                DiffStat(additions: diff.additions, deletions: diff.deletions)
            }
            HStack(spacing: 6) {
                Text("@\(diff.metadata.author.login) wants to merge")
                Text(diff.metadata.headRef).monospaced()
                Text("into")
                Text(diff.metadata.baseRef).monospaced()
                if let issueIdentifier {
                    Text("· \(issueIdentifier)")
                }
                Spacer()
                Text("\(viewedCount) of \(diff.files.count) files viewed")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if !diff.reviews.isEmpty {
                reviews
            }
            if diff.filesTruncated {
                Label(
                    "GitHub lists at most 3,000 files. Open the pull request on GitHub to see the rest.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var reviews: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(diff.reviews) { review in
                    Text("@\(review.author.login) \(review.state.label)")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(reviewColor(review.state).opacity(0.2)))
                        .foregroundStyle(reviewColor(review.state))
                        .help(review.body.isEmpty ? review.state.label : review.body)
                }
            }
        }
    }

    private var stateColor: Color {
        switch diff.metadata.state {
        case .open: .green
        case .draft: .secondary
        case .merged: .purple
        case .closed: .red
        }
    }

    private func reviewColor(_ state: PullRequestReview.State) -> Color {
        switch state {
        case .approved: .green
        case .changesRequested: .red
        case .commented, .dismissed, .pending: .secondary
        }
    }
}

struct DiffStat: View {
    var additions: Int
    var deletions: Int

    var body: some View {
        HStack(spacing: 4) {
            Text("+\(additions)").foregroundStyle(.green)
            Text("−\(deletions)").foregroundStyle(.red)
        }
        .font(.caption.monospacedDigit().weight(.medium))
    }
}

/// The changed files with their +/- counts, comment counts and local
/// "viewed" checkboxes, under the Guide's section titles when `groups` is
/// set. `List` only builds the rows on screen.
struct PullRequestFileList: View {
    var diff: PullRequestDiff
    var model: PullRequestReviewModel
    @Binding var selection: PullRequestFileDiff.ID?
    /// The Diff tab's Grouped view: the Guide's sections in order.
    var groups: [GuideDiffGroup]?

    var body: some View {
        List(selection: $selection) {
            if let groups {
                ForEach(groups) { (group: GuideDiffGroup) in
                    Section {
                        rows(group.files)
                    } header: {
                        groupHeader(group)
                    }
                }
            } else {
                Section("\(diff.files.count) files") {
                    rows(diff.files)
                }
            }
        }
    }

    private func rows(_ files: [PullRequestFileDiff]) -> some View {
        ForEach(files) { file in
            row(file)
                .tag(file.id)
        }
    }

    private func groupHeader(_ group: GuideDiffGroup) -> some View {
        HStack(spacing: 6) {
            GuideKindLabel(kind: group.kind)
            Text(group.title)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Text("\(group.files.count)")
                .monospacedDigit()
        }
        .help(group.title)
    }

    private func row(_ file: PullRequestFileDiff) -> some View {
        HStack(spacing: 8) {
            ViewedToggle(isOn: viewed(file))
            Image(systemName: FileStatusStyle.symbol(file.file.status))
                .foregroundStyle(FileStatusStyle.color(file.file.status))
                .help(file.file.status.capitalized)
            VStack(alignment: .leading, spacing: 1) {
                Text(fileName(file.file.filename))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .opacity(model.isViewed(file) ? 0.55 : 1)
                Text(directory(file.file.filename))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 4)
            if file.threadCount > 0 {
                Label("\(file.threadCount)", systemImage: "text.bubble")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            DiffStat(additions: file.file.additions, deletions: file.file.deletions)
        }
        .help(file.file.filename)
    }

    private func viewed(_ file: PullRequestFileDiff) -> Binding<Bool> {
        Binding(
            get: { model.isViewed(file) },
            set: { model.setViewed($0, for: file) }
        )
    }

    private func fileName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    private func directory(_ path: String) -> String {
        let parts = path.split(separator: "/")
        return parts.count > 1 ? parts.dropLast().joined(separator: "/") : "/"
    }
}

/// A "Viewed" checkbox. On macOS it uses the native checkbox style.
struct ViewedToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle("Viewed", isOn: $isOn)
            .labelsHidden()
            .help(isOn ? "Viewed. Uncheck to mark as not viewed" : "Mark as viewed")
        #if os(macOS)
            .toggleStyle(.checkbox)
        #endif
    }
}

enum FileStatusStyle {
    static func symbol(_ status: String) -> String {
        switch status {
        case "added": "plus.square"
        case "removed": "minus.square"
        case "renamed", "copied": "arrow.right.square"
        default: "pencil.line"
        }
    }

    static func color(_ status: String) -> Color {
        switch status {
        case "added": .green
        case "removed": .red
        case "renamed", "copied": .blue
        default: .orange
        }
    }
}
