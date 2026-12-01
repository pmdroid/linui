#if os(macOS)
    import LinUIAgent
    import LinUICore
    import SwiftUI

    /// One run's transcript as it streams: agent messages as Markdown,
    /// thoughts and prompts collapsed, tool calls and refused permission
    /// requests as compact rows, the plan, and token use. It follows the
    /// newest entry.
    struct AgentTranscriptView: View {
        let run: AgentRun

        var body: some View {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(run.transcript.entries.enumerated()), id: \.offset) { _, entry in
                            AgentTranscriptEntryView(entry: entry)
                        }
                        footer
                        Color.clear
                            .frame(height: 1)
                            .id(Self.bottom)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: run.transcript) { (_: AgentTranscript, _: AgentTranscript) in
                    proxy.scrollTo(Self.bottom, anchor: .bottom)
                }
                .onChange(of: run.id) { (_: UUID, _: UUID) in
                    proxy.scrollTo(Self.bottom, anchor: .bottom)
                }
            }
        }

        private static let bottom = "transcript-bottom"

        @ViewBuilder
        private var footer: some View {
            if run.status.isRunning {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Working…")
                        .font(.caption)
                        .foregroundStyle(LinUITheme.secondaryText)
                }
            }
            if let usage = run.transcript.usage?.summary {
                Text(usage)
                    .font(.caption)
                    .foregroundStyle(LinUITheme.secondaryText)
            }
        }
    }

    struct AgentTranscriptEntryView: View {
        let entry: AgentTranscript.Entry

        var body: some View {
            switch entry {
            case let .prompt(record):
                AgentPromptRow(record: record)
            case let .steering(note):
                Label(note, systemImage: "person.fill")
                    .font(.callout)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinUITheme.accentFill.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
            case let .message(text):
                MarkdownView(document: MarkdownDocument(parsing: text), font: .callout)
            case let .thought(text):
                AgentThoughtRow(text: text)
            case let .toolCall(call):
                AgentToolCallRow(call: call)
            case let .permission(request):
                AgentPermissionRow(request: request)
            case let .plan(plan):
                LocalAgentPlanView(plan: plan)
            case let .notice(text):
                Text(text)
                    .font(.caption)
                    .italic()
                    .foregroundStyle(LinUITheme.secondaryText)
            }
        }
    }

    /// A rounded, hairline-bordered box for compact rows.
    private struct TranscriptBox: ViewModifier {
        func body(content: Content) -> some View {
            content
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LinUITheme.card, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(LinUITheme.hairline))
        }
    }

    private extension View {
        func transcriptBox() -> some View {
            modifier(TranscriptBox())
        }
    }

    /// What LinUI sent, collapsed: its size and context titles.
    struct AgentPromptRow: View {
        let record: AgentPromptRecord

        var body: some View {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.instructions)
                        .lineLimit(6)
                    ForEach(Array(record.context.enumerated()), id: \.offset) { _, item in
                        Text("· \(item.title)")
                            .foregroundStyle(LinUITheme.secondaryText)
                    }
                }
                .font(.caption)
                .textSelection(.enabled)
            } label: {
                Text("Prompt · \(record.size.formatted()) characters")
                    .font(.caption)
                    .foregroundStyle(LinUITheme.secondaryText)
            }
            .transcriptBox()
        }
    }

    /// Collapsed by default.
    struct AgentThoughtRow: View {
        let text: String
        @State private var isExpanded = false

        var body: some View {
            DisclosureGroup(isExpanded: $isExpanded) {
                Text(text)
                    .font(.callout)
                    .foregroundStyle(LinUITheme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            } label: {
                Text("Thought")
                    .font(.callout)
                    .foregroundStyle(LinUITheme.secondaryText)
            }
            .transcriptBox()
        }
    }

    /// "Read ConflictResolver.swift … done", with its first lines of output.
    struct AgentToolCallRow: View {
        let call: AgentToolCall

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(call.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(statusColor)
                }
                if let detail {
                    Text(detail)
                        .font(.caption.monospaced())
                        .foregroundStyle(LinUITheme.secondaryText)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
            }
            .transcriptBox()
        }

        private var detail: String? {
            if let output = call.output?.trimmingCharacters(in: .whitespacesAndNewlines), !output.isEmpty {
                return output
            }
            return call.locations.isEmpty ? nil : call.locations.joined(separator: " · ")
        }

        private var statusText: String {
            switch call.status {
            case .pending: "pending"
            case .inProgress: "running"
            case .completed: "done"
            case .failed: "failed"
            }
        }

        private var statusColor: Color {
            switch call.status {
            case .completed: Color.green
            case .failed: LinUITheme.warning
            case .pending, .inProgress: LinUITheme.secondaryText
            }
        }
    }

    /// A permission request the agent made and LinUI refused.
    struct AgentPermissionRow: View {
        let request: AgentPermissionRequest

        var body: some View {
            HStack(alignment: .firstTextBaseline) {
                Label("Asked to \(request.title)", systemImage: "lock.shield")
                    .font(.callout)
                    .lineLimit(2)
                Spacer()
                Text(request.answer)
                    .font(.caption)
                    .foregroundStyle(LinUITheme.warning)
            }
            .transcriptBox()
            .help("LinUI never lets the agent change anything; every permission request is refused.")
        }
    }

    private struct LocalAgentPlanView: View {
        let plan: [AgentPlanEntry]

        var body: some View {
            VStack(alignment: .leading, spacing: 5) {
                Text("PLAN")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LinUITheme.secondaryText)
                ForEach(Array(plan.enumerated()), id: \.offset) { _, entry in
                    Label {
                        Text(entry.content)
                            .font(.callout)
                    } icon: {
                        Image(systemName: Self.symbol(entry.status))
                            .foregroundStyle(entry.status == .completed ? Color.green : LinUITheme.accent)
                    }
                }
            }
            .transcriptBox()
        }

        private static func symbol(_ status: AgentPlanEntry.Status) -> String {
            switch status {
            case .completed: "checkmark.square.fill"
            case .inProgress: "arrow.right.square"
            case .pending: "square"
            }
        }
    }
#endif
