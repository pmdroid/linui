import LinUICore
import SwiftUI

struct InboxListView: View {
    var bucket: InboxBucket?
    var items: [InboxItem]
    @Binding var itemID: InboxItem.ID?
    @Binding var showsUnreadOnly: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(LinUITheme.hairline)
            if items.isEmpty {
                ContentUnavailableView(
                    showsUnreadOnly ? "All caught up" : "Nothing in this inbox",
                    systemImage: "checkmark.circle",
                    description: Text("This sample inbox has no matching notifications.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(items, selection: $itemID) { item in
                    row(item)
                        .tag(item.id)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .background(LinUITheme.list)
        .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 460)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bucket?.name ?? "Inbox")
                    .font(.headline)
                Text("\(bucket?.unreadCount ?? 0) unread")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Picker("Filter", selection: $showsUnreadOnly) {
                Text("All").tag(false)
                Text("Unread").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 150)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func row(_ item: InboxItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(item.isUnread ? LinUITheme.unread : Color.clear)
                .frame(width: 7, height: 7)
                .padding(.top, 6)
                .accessibilityLabel(item.isUnread ? "Unread" : "Read")
            AvatarView(person: item.actor, size: 28)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.actor.displayName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(RelativeTime.string(from: item.createdAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    if let identifier = item.issueIdentifier {
                        Text(identifier)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LinUITheme.accent)
                    }
                    Text(item.title)
                        .font(.subheadline)
                        .lineLimit(1)
                }
                Text(subtitle(for: item))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func subtitle(for item: InboxItem) -> String {
        if item.snippet.isEmpty {
            return item.eventLabel
        }
        return "\(item.eventLabel) · \(item.snippet)"
    }
}
