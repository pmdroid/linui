import GitHubAPI
import LinUIAgent
import SwiftUI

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

struct PullRequestFileList: View {
    var diff: PullRequestDiff
    var files: [PullRequestFileDiff]
    var model: PullRequestReviewModel
    var suggestion: ReviewSuggestionModel
    @Binding var selection: PullRequestFileDiff.ID?
    @Binding var filter: String
    var filterFocus: FocusState<Bool>.Binding
    @State private var collapsedFolders: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(model.viewedCount) of \(diff.files.count) files viewed")
                .font(.caption)
            ProgressView(value: Double(model.viewedCount), total: Double(max(1, diff.files.count)))
            TextField("Filter files", text: $filter)
                .textFieldStyle(.roundedBorder)
                .focused(filterFocus)
            List(selection: $selection) {
                ForEach(ReviewFileFolder.group(visible)) { folder in
                    if folder.path.isEmpty {
                        rows(folder.files)
                    } else {
                        DisclosureGroup(isExpanded: folderExpansion(folder.path)) {
                            rows(folder.files)
                        } label: {
                            folderLabel(folder.path)
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
        .padding(10)
    }

    private var visible: [PullRequestFileDiff] {
        files.filter { filter.isEmpty || $0.id.localizedCaseInsensitiveContains(filter) }
    }

    private func folderExpansion(_ path: String) -> Binding<Bool> {
        Binding(
            get: { !collapsedFolders.contains(path) },
            set: { expanded in
                if expanded {
                    collapsedFolders.remove(path)
                } else {
                    collapsedFolders.insert(path)
                }
            }
        )
    }

    private func rows(_ files: [PullRequestFileDiff]) -> some View {
        ForEach(files) { file in
            row(file).tag(file.id)
        }
    }

    private func folderLabel(_ folder: String) -> some View {
        let children = diff.files.filter { directory($0.id) == folder }
        return HStack {
            ViewedToggle(isOn: Binding(
                get: { children.allSatisfy { model.isViewed($0) } },
                set: { value in children.forEach { model.setViewed(value, for: $0) } }
            ))
            Text(folder).lineLimit(1).truncationMode(.head)
        }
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
                    .opacity(model.isViewed(file) || DiffFileClassifier
                        .classify(file.id) == .lowSignal ? 0.55 : 1)
                Text(directory(file.file.filename))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 4)
            if let severity = ReviewCommentSeverity.allCases.first(where: { severity in
                suggestion.visibleComments.contains { $0.path == file.id && $0.severity == severity }
            }) {
                Circle().fill(severity.tint).frame(width: 6, height: 6)
                    .accessibilityLabel("Codex suggestion")
            }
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
