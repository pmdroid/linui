import GitHubAPI
import LinUIAgent
import LinUICore
import SwiftUI

/// The review pane's Guide tab: the grouped story of the change when there
/// is a Guide, and otherwise why not. With the agent off it explains that
/// and offers the same opt-in as Settings › Agent; it never calls the agent.
struct GuideTabView: View {
    var guide: ReviewGuideModel
    var diff: PullRequestDiff
    var layout: DiffLayout
    /// Turns the agent on. Nil where the window has no account.
    var agent: AgentPreferences?
    var showInDiff: (PullRequestFileDiff.ID) -> Void
    var showDiff: () -> Void

    var body: some View {
        if let outline = guide.outline, let generated = guide.generated {
            VStack(spacing: 0) {
                if guide.isStale {
                    GuideStaleBanner(guide: guide, generated: generated)
                    Divider()
                }
                GuideOutlineView(outline: outline, diff: diff, layout: layout, showInDiff: showInDiff)
                    // A new Guide starts with its own sections open.
                    .id(generated.createdAt)
                Divider()
                GuideFooter(guide: guide, generated: generated)
            }
        } else {
            GuideStatusView(guide: guide, agent: agent, showDiff: showDiff)
        }
    }
}

/// Over a Guide made for an older head commit: which commit it describes,
/// and Regenerate for the loaded one. The Guide stays readable meanwhile.
private struct GuideStaleBanner: View {
    var guide: ReviewGuideModel
    var generated: GeneratedGuide

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(LinUITheme.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text("Out of date: this guide is for \(GuideTabText.shortSHA(generated.headSHA)).")
                    .font(.callout.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if guide.isGenerating {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button("Regenerate") {
                    guide.regenerate()
                }
                .disabled(!guide.canRegenerate)
                .help(guide.canRegenerate
                    ? "Ask the agent for a guide of the latest commit"
                    : "Turn the agent on in Settings › Agent to make a new guide")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(LinUITheme.warning.opacity(0.08))
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let head = GuideTabText.shortSHA(guide.headSHA)
        if guide.canRegenerate || guide.isGenerating {
            return "The pull request has new commits (now \(head)). Files changed since are listed at the end."
        }
        return "The pull request has new commits (now \(head)). Turn the agent on to regenerate it."
    }
}

/// Under the Guide: Regenerate, where the Guide came from, and a running or
/// failed regeneration.
private struct GuideFooter: View {
    var guide: ReviewGuideModel
    var generated: GeneratedGuide

    var body: some View {
        HStack(spacing: 10) {
            Button("Regenerate") {
                guide.regenerate()
            }
            .disabled(!guide.canRegenerate)
            .help(regenerateHelp)
            status
            Spacer(minLength: 8)
            Text("The Diff tab's Grouped view uses these sections.")
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .font(.caption)
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var status: some View {
        switch guide.phase {
        case let .generating(progress):
            ProgressView()
                .controlSize(.mini)
            Text(GuideProgressText.text(progress))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        case let .failed(failure):
            Label("Couldn't regenerate: \(failure.message)", systemImage: "exclamationmark.triangle")
                .foregroundStyle(LinUITheme.warning)
                .lineLimit(1)
                .help(failure.message)
        default:
            Text(origin)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var origin: String {
        let head = generated.headSHA.map { " · \($0.prefix(7))" } ?? ""
        if generated.isSample {
            return "Sample guide\(head)"
        }
        if guide.isStale {
            return "Out of date\(head)"
        }
        if generated.isCached {
            return "Cached\(head)"
        }
        return "Made \(generated.createdAt.formatted(date: .omitted, time: .shortened))\(head)"
    }

    private var regenerateHelp: String {
        if generated.isSample {
            return "Load the sample guide again. The sample workspace never calls an agent."
        }
        return guide.canRegenerate
            ? "Ask the agent for a new guide of this pull request"
            : "Turn the agent on in Settings › Agent to make a new guide"
    }
}

/// The Guide tab without a Guide: loading, being made, failed, or the agent
/// is off.
private struct GuideStatusView: View {
    var guide: ReviewGuideModel
    var agent: AgentPreferences?
    var showDiff: () -> Void

    var body: some View {
        switch guide.phase {
        case let .agentOff(reason):
            GuideAgentOffView(reason: reason, agent: agent, showDiff: showDiff)
        case let .failed(failure):
            ContentUnavailableView {
                Label("The guide couldn't be made", systemImage: "exclamationmark.triangle")
            } description: {
                Text(failure.message)
            } actions: {
                Button("Try Again") {
                    guide.regenerate()
                }
                .disabled(!guide.canRegenerate)
                Button("Show Diff", action: showDiff)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .generating(progress):
            progressView(GuideProgressText.text(progress))
        case .lookingUp:
            progressView("Looking for a saved guide…")
        case .waitingForDiff, .idle, .ready:
            progressView("Preparing the guide…")
        }
    }

    private func progressView(_ text: String) -> some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(text)
                .foregroundStyle(.secondary)
            Text("The guide groups the change into sections, core first, with each group's hunks inline.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
            Button("Show Diff Meanwhile", action: showDiff)
                .controlSize(.small)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum GuideProgressText {
    static func text(_ progress: GuideProgress?) -> String {
        switch progress {
        case nil, .startingAgent:
            "Starting the agent…"
        case let .splitting(files, parts):
            "Splitting \(files.formatted()) files into \(parts) parts…"
        case let .waitingForAgent(part, parts, attempt):
            prefix(part, parts) + (attempt > 1 ? "Asking the agent to correct its guide…" : "Grouping files…")
        case let .writing(part, parts, section):
            prefix(part, parts) + (section.map { "\($0.title)…" } ?? "Grouping files…")
        case .validating:
            "Checking the guide against the diff…"
        case let .merging(parts):
            "Merging \(parts) parts into one guide…"
        }
    }

    /// "Part 3 of 6 · " for a split pull request.
    private static func prefix(_ part: Int, _ parts: Int) -> String {
        parts > 1 ? "Part \(part) of \(parts) · " : ""
    }
}

enum GuideTabText {
    static func shortSHA(_ sha: String?) -> String {
        sha.map { String($0.prefix(7)) } ?? "an earlier commit"
    }
}

/// The agent is off: what a guide is, why there is none, and the same
/// opt-in as Settings › Agent (the privacy note, then Turn On). Nothing is
/// sent from here.
struct GuideAgentOffView: View {
    var reason: GuideAgentOffReason
    var agent: AgentPreferences?
    var showDiff: () -> Void

    @State private var confirmsEnable = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label("Guided review", systemImage: "sparkles")
                    .font(.headline)
                Text(
                    "A guide groups this pull request into ordered sections: the core change first, then "
                        + "supporting code, tests, configuration and generated files, each with its hunks inline."
                )
                .fixedSize(horizontal: false, vertical: true)
                Label(reason.message, systemImage: "lock")
                    .foregroundStyle(LinUITheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                Text(AgentPrivacyNote.text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                actions
                Text("Nothing is sent to the agent until you turn it on.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(maxWidth: 560, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LinUITheme.card))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(LinUITheme.hairline, lineWidth: 1)
            }
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .alert("Turn on the agent?", isPresented: $confirmsEnable) {
            Button("Turn On") {
                agent?.enable(acknowledgingPrivacyNote: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(AgentPrivacyNote.text)
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if canTurnOn {
                Button(turnOnTitle) {
                    turnOn()
                }
                .buttonStyle(.borderedProminent)
            }
            AgentSettingsButton()
            Button("Show Diff", action: showDiff)
        }
    }

    /// Off or with an unacknowledged note, the Guide tab can turn the agent
    /// on; a backend this build can't run needs Settings.
    private var canTurnOn: Bool {
        guard agent != nil else {
            return false
        }
        switch reason {
        case .disabled, .privacyNoteNotAcknowledged:
            return true
        case .backendUnavailable, .noBackend:
            return false
        }
    }

    private var turnOnTitle: String {
        reason == .privacyNoteNotAcknowledged ? "Review Privacy Note…" : "Turn On Agent…"
    }

    /// Like Settings › Agent's switch: the privacy note first unless the
    /// current one was already acknowledged.
    private func turnOn() {
        guard let agent else {
            return
        }
        if agent.settings.hasAcknowledgedPrivacyNote {
            agent.enable(acknowledgingPrivacyNote: false)
        } else {
            confirmsEnable = true
        }
    }
}

/// Opens Settings › Agent.
struct AgentSettingsButton: View {
    @AppStorage(SettingsView.Tab.storageKey) private var settingsTab = SettingsView.Tab.general
    @Environment(\.openLinUISettings) private var openLinUISettings
    #if os(macOS)
        @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        Button("Agent Settings…") {
            settingsTab = .agent
            #if os(macOS)
                openSettings()
            #else
                openLinUISettings?()
            #endif
        }
        .help("Open Settings › Agent")
    }
}
