import LinUICore
import SwiftUI

struct IssueDetailView: View {
    var item: InboxItem?
    var detail: IssueDetail?

    var body: some View {
        Group {
            if let item {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        notification(item)
                        if let detail {
                            issue(detail)
                        }
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ContentUnavailableView(
                    "No notification selected",
                    systemImage: "tray",
                    description: Text("Choose a row to read the message and the issue.")
                )
            }
        }
        .background(LinUITheme.detail)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func notification(_ item: InboxItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                AvatarView(person: item.actor, size: 22)
                Text(item.actor.displayName)
                    .font(.subheadline.weight(.semibold))
                Text(item.eventLabel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(RelativeTime.string(from: item.createdAt, style: .sentence))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !item.snippet.isEmpty {
                Text(item.snippet)
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("Reply to \(item.actor.displayName)…")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(LinUITheme.hairline, lineWidth: 1)
                }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LinUITheme.card))
    }

    private func issue(_ detail: IssueDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Issue")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(detail.identifier)
                .font(.caption.weight(.semibold))
                .foregroundStyle(LinUITheme.accent)
            Text(detail.title)
                .font(.title3.weight(.semibold))
                .textSelection(.enabled)
            chipRow(for: detail)
            Text(detail.descriptionText)
                .font(.body)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if !detail.comments.isEmpty {
                Text("Activity · \(detail.comments.count) comments")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                ForEach(detail.comments) { comment in
                    commentRow(comment)
                }
            }
        }
    }

    private func chipRow(for detail: IssueDetail) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(detail.stateName, tint: Color(hex: detail.stateColor) ?? .gray)
                if let priority = detail.priorityLabel {
                    chip(priority, tint: Color(red: 0.86, green: 0.45, blue: 0.22))
                }
                if let assignee = detail.assignee {
                    chip(assignee.displayName, tint: LinUITheme.accent)
                }
                ForEach(Array(detail.labels.enumerated()), id: \.offset) { _, label in
                    chip(label.name, tint: Color(hex: label.color) ?? LinUITheme.accent)
                }
                if let project = detail.projectName {
                    chip(project, tint: LinUITheme.accent)
                }
                if let due = detail.dueDate {
                    chip(dueLabel(due), tint: .secondary)
                }
            }
        }
    }

    private func chip(_ title: String, tint: Color) -> some View {
        Text(title)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(tint.opacity(0.22)))
            .foregroundStyle(tint)
            .overlay {
                Capsule().stroke(tint.opacity(0.35), lineWidth: 1)
            }
    }

    private func commentRow(_ comment: IssueComment) -> some View {
        HStack(alignment: .top, spacing: 8) {
            AvatarView(person: comment.author, size: 22)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(comment.author.displayName)
                        .font(.subheadline.weight(.semibold))
                    Text(RelativeTime.string(from: comment.createdAt, style: .sentence))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(comment.body)
                    .font(.callout)
                    .textSelection(.enabled)
            }
        }
    }

    private func dueLabel(_ raw: String) -> String {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: raw) else {
            return raw
        }
        let display = DateFormatter()
        display.calendar = parser.calendar
        display.locale = parser.locale
        display.timeZone = parser.timeZone
        display.dateFormat = "MMM d"
        return display.string(from: date)
    }
}
