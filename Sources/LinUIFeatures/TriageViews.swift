import LinUIAgent
import LinUICore
import SwiftUI

/// What the list and detail views need to show triage and act on it. The
/// closures belong to `MainWindow`, which moves the selection and opens links.
struct TriageControls {
    let coordinator: TriageCoordinator
    /// Picks a suggested action: writes ask for confirmation, a reply fills the composer.
    let choose: @MainActor (TriageAction, InboxItem.ID) -> Void
    let dismiss: @MainActor (InboxItem.ID) -> Void
    /// Hide similar… on an Ignore suggestion: offers a mute rule, which the
    /// user then accepts or declines.
    var hideSimilar: @MainActor (InboxItem.ID) -> Void = { _ in }

    @MainActor
    func state(for id: InboxItem.ID) -> TriageCoordinator.ItemState? {
        coordinator.state(for: id)
    }

    @MainActor
    func canHideSimilar(_ id: InboxItem.ID) -> Bool {
        coordinator.canHideSimilar(id)
    }
}

/// The priority chip: Urgent, Soon, Later, Ignore.
struct TriagePriorityBadge: View {
    var priority: TriagePriority

    var body: some View {
        Text(priority.title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private var color: Color {
        switch priority {
        case .urgent: LinUITheme.tint(.orange)
        case .soon: LinUITheme.tint(.yellow)
        case .later: LinUITheme.tint(.blue)
        case .ignore: LinUITheme.tint(.gray)
        }
    }
}

/// The suggested actions as buttons, then Dismiss. The first action is the
/// prominent one. Each button only picks the action; `TriageControls.choose`
/// decides whether it needs confirmation.
struct TriageActionChips: View {
    var suggestion: TriageSuggestion
    var controls: TriageControls

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(suggestion.actions.dropFirst().enumerated()), id: \.offset) { _, action in
                chip(action)
                    .buttonStyle(.bordered)
            }
            Spacer(minLength: 4)
            if controls.canHideSimilar(suggestion.notificationID) {
                Button("Hide similar…") {
                    controls.hideSimilar(suggestion.notificationID)
                }
                .buttonStyle(.bordered)
                .help(
                    "Offer a mute rule for notifications like this one. Nothing changes until you confirm it."
                )
            }
            Button("Dismiss") {
                controls.dismiss(suggestion.notificationID)
            }
            .buttonStyle(.bordered)
            .help("Hide this suggestion. Nothing changes in Linear.")
            if let primary = suggestion.actions.first {
                chip(primary)
                    .buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.small)
    }

    private func chip(_ action: TriageAction) -> some View {
        Button {
            controls.choose(action, suggestion.notificationID)
        } label: {
            Label(action.title, systemImage: action.symbolName)
                .labelStyle(.titleOnly)
                .lineLimit(1)
        }
        .help(tooltip(for: action))
    }

    private func tooltip(for action: TriageAction) -> String {
        switch action {
        case .reply: "Put the suggested reply in the composer. It isn’t sent until you send it."
        case .openPullRequest: "Open the linked pull request."
        case .openIssue: "Open the issue in Linear."
        default: "\(action.title)… You confirm before Linear changes."
        }
    }
}

/// Under a list row: priority, the one-line summary, and the action chips.
/// A row still being triaged or without a usable answer says so quietly.
struct TriageRowAccessory: View {
    var itemID: InboxItem.ID
    var controls: TriageControls

    var body: some View {
        switch controls.state(for: itemID) {
        case let .suggested(suggestion):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    TriagePriorityBadge(priority: suggestion.priority)
                    Image(systemName: "sparkle")
                        .font(.caption2)
                        .foregroundStyle(LinUITheme.accent)
                    Text(suggestion.summary)
                        .font(.caption)
                        .foregroundStyle(LinUITheme.mention)
                        .lineLimit(1)
                }
                .help(suggestion.reason ?? suggestion.summary)
                TriageActionChips(suggestion: suggestion, controls: controls)
            }
        case .pending:
            Label("Triaging…", systemImage: "sparkle")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        case let .unavailable(reason):
            Label("Triage unavailable", systemImage: "sparkle")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .help(reason)
        case nil:
            EmptyView()
        }
    }
}

/// The detail pane's suggestion card, above the notification.
struct TriageSuggestionCard: View {
    var suggestion: TriageSuggestion
    var controls: TriageControls

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkle")
                    .foregroundStyle(LinUITheme.accent)
                Text(controls.coordinator.agentName)
                    .fontWeight(.semibold)
                Text("suggestion")
                    .foregroundStyle(.secondary)
                TriagePriorityBadge(priority: suggestion.priority)
                Spacer()
            }
            .font(.subheadline)
            Text(suggestion.summary)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if let reason = suggestion.reason {
                Text(reason)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TriageActionChips(suggestion: suggestion, controls: controls)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LinUITheme.card))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(LinUITheme.accent.opacity(0.45), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(controls.coordinator.agentName) suggestion, \(suggestion.priority.title)")
    }
}

/// Above the list: how many suggestions there are, that triage is running,
/// or why it isn't available. The inbox works the same either way.
struct TriageStatusBanner: View {
    var coordinator: TriageCoordinator

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkle")
                .foregroundStyle(isFailed ? Color.orange : LinUITheme.accent)
            Text(message)
                .font(.caption)
                .foregroundStyle(isFailed ? Color.secondary : Color.primary)
                .lineLimit(2)
                .help(message)
            Spacer(minLength: 4)
            if case .running = coordinator.status {
                ProgressView()
                    .controlSize(.mini)
            }
            if isFailed {
                Button("Retry") {
                    coordinator.retry()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(LinUITheme.card))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(LinUITheme.hairline, lineWidth: 1)
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
    }

    private var isFailed: Bool {
        if case .failed = coordinator.status {
            return true
        }
        return false
    }

    private var message: String {
        let name = coordinator.agentName
        switch coordinator.status {
        case let .running(count):
            return "\(name) is triaging \(count) notification\(count == 1 ? "" : "s")…"
        case let .failed(message):
            return "Triage unavailable. \(message)"
        case .idle:
            let count = coordinator.suggestionCount
            return count == 0 ? "\(name) · no suggestions" : "\(name) · \(count) suggestion\(count == 1 ? "" : "s")"
        }
    }
}
