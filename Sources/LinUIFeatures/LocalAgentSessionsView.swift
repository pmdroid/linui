#if os(macOS)
    import LinUIAgent
    import LinUICore
    import SwiftUI

    public extension EnvironmentValues {
        @Entry var copyLocalAgentTranscript: (@MainActor (String) -> Void)?
    }

    /// The Local agent tab: recent runs on top, the selected run's live
    /// transcript, and its controls (steering note, Stop, Retry, Copy, Open).
    /// While the agent is off it only explains that nothing is recorded.
    struct LocalAgentSessionsView: View {
        let runs: AgentRunLog
        /// Why the agent is off, from Settings › Agent; nil when it is on.
        let offReason: AgentOffReason?
        var body: some View {
            if !runs.isRecording {
                LocalAgentMessage(
                    systemImage: "sparkle",
                    title: "The local agent is off",
                    detail: (offReason ?? .disabled).message
                        + " Nothing is recorded while it is off."
                ) {
                    AgentSettingsButton()
                }
            } else if runs.runs.isEmpty {
                LocalAgentMessage(
                    systemImage: "sparkle",
                    title: "No agent runs yet",
                    detail: "Review suggestions appear here while the agent works on them."
                )
            } else {
                VStack(spacing: 0) {
                    AgentRunList(runs: runs)
                    Divider()
                    if let run = runs.selectedRun {
                        AgentTranscriptView(run: run)
                        Divider()
                        AgentRunControls(run: run, runs: runs)
                            .id(run.id)
                    }
                }
            }
        }
    }

    /// Active and recent runs, newest first.
    struct AgentRunList: View {
        let runs: AgentRunLog

        var body: some View {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(runs.runs) { run in
                        AgentRunRow(run: run, isSelected: run.id == runs.selectedRun?.id) {
                            runs.selectedRunID = run.id
                        }
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 190)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "Suggestion · atlas-sync#1287", "24s · Codex via ACP", and the status.
    struct AgentRunRow: View {
        let run: AgentRun
        let isSelected: Bool
        let select: @MainActor () -> Void

        var body: some View {
            Button {
                select()
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(run.title)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                        detail
                    }
                    Spacer(minLength: 8)
                    AgentRunStatusBadge(status: run.status)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
                .background(
                    isSelected ? LinUITheme.selectedFill : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }

        @ViewBuilder
        private var detail: some View {
            if run.status.isRunning {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    detailText(now: context.date)
                }
            } else {
                detailText(now: run.endedAt ?? run.startedAt)
            }
        }

        private func detailText(now: Date) -> some View {
            Text(AgentRun.durationLabel(run.duration(now: now)) + " · " + run.backend.title)
                .font(.caption)
                .foregroundStyle(LinUITheme.secondaryText)
                .monospacedDigit()
        }
    }

    struct AgentRunStatusBadge: View {
        let status: AgentRunStatus

        var body: some View {
            Text(status.label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(color.opacity(0.15), in: Capsule())
        }

        private var color: Color {
            switch status {
            case .running: LinUITheme.accent
            case .done: Color.green
            case .failed: LinUITheme.warning
            case .cancelled: LinUITheme.secondaryText
            }
        }
    }

    /// The steering field and the run's buttons.
    struct AgentRunControls: View {
        let run: AgentRun
        let runs: AgentRunLog
        @Environment(\.copyLocalAgentTranscript) private var copyTranscript
        @Environment(\.openURL) private var openURL
        @State private var note = ""

        private var canSteer: Bool {
            runs.canSteer(run.id)
        }

        var body: some View {
            VStack(spacing: 8) {
                TextField(placeholder, text: $note)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!canSteer)
                    .onSubmit {
                        steer()
                    }
                    .help(canSteer ? "Runs the job again with your note, like Regenerate." : placeholder)
                HStack(spacing: 8) {
                    if run.status.isRunning {
                        Button(role: .destructive) {
                            runs.cancel(run.id)
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                        }
                        .disabled(runs.isCancelRequested(run.id))
                    }
                    Button("Retry") {
                        runs.retry(run.id)
                    }
                    .disabled(!runs.canRetry(run.id))
                    .help(runs.canRetry(run.id) ? "Run the same job again" : Self.ownerGone(run.job))
                    if let copyTranscript {
                        Button("Copy") {
                            copyTranscript(run.transcript.plainText)
                        }
                        .help("Copy the transcript")
                    }
                    Spacer()
                    openButton
                }
            }
            .padding(12)
        }

        @ViewBuilder
        private var openButton: some View {
            if let pullRequest = run.job.pullRequest {
                Button {
                    openURL(pullRequest.url)
                } label: {
                    Label("Open PR #\(pullRequest.number)", systemImage: "arrow.up.right.square")
                }
                .help("Open the pull request on GitHub")
            } else {
                Button {
                    openURL(InboxDeepLink.url(itemID: nil))
                } label: {
                    Label("Open Inbox", systemImage: "tray")
                }
            }
        }

        private var placeholder: String {
            if canSteer {
                return "Steer this session… e.g. regroup tests separately"
            }
            return Self.ownerGone(run.job)
        }

        private func steer() {
            let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, canSteer else {
                return
            }
            runs.steer(run.id, note: text)
            note = ""
        }

        static func ownerGone(_ job: AgentJob) -> String {
            switch job.kind {
            case .triage:
                "This run is available as a transcript"
            case .legacy, .suggestion:
                "Open this pull request's review to run it again"
            }
        }
    }

    struct LocalAgentMessage<Accessory: View>: View {
        let systemImage: String
        let title: String
        let detail: String
        @ViewBuilder var accessory: Accessory

        var body: some View {
            VStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(LinUITheme.secondaryText)
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(LinUITheme.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                accessory
            }
            .padding(24)
            .frame(maxWidth: 360)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    extension LocalAgentMessage where Accessory == EmptyView {
        init(systemImage: String, title: String, detail: String) {
            self.init(systemImage: systemImage, title: title, detail: detail) {
                EmptyView()
            }
        }
    }

#endif
