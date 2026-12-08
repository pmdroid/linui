import LinUICore
import SwiftUI

/// A session's status as a pill, worded like Linear's web app.
struct AgentStatusPill: View {
    var status: LinearAgentSessionStatus
    var activeTint = LinUITheme.tint(.purple)

    var body: some View {
        Text(status.title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.16)))
            .fixedSize()
            .accessibilityLabel("Status: \(status.title)")
    }

    var tint: Color {
        switch status {
        case .active: activeTint
        case .awaitingInput: LinUITheme.tint(.yellow)
        case .stopping: LinUITheme.tint(.orange)
        case .complete: LinUITheme.tint(.green)
        case .error: LinUITheme.tint(.red)
        case .pending, .stale: LinUITheme.tint(.gray)
        }
    }
}

struct AgentActivityRow: View {
    var activity: LinearAgentActivity

    var body: some View {
        switch activity.content {
        case let .thought(body):
            Text(body)
                .font(.callout)
                .foregroundStyle(LinUITheme.secondaryText)
                .textSelection(.enabled)
        case let .action(action, parameter, result):
            actionRow(action: action, parameter: parameter, result: result)
        case let .response(body), let .prompt(body):
            MarkdownView(document: MarkdownDocument(parsing: body), font: .callout)
        case let .error(body):
            Label {
                Text(body)
                    .font(.callout)
                    .textSelection(.enabled)
            } icon: {
                Image(systemName: "exclamationmark.octagon.fill")
                    .foregroundStyle(LinUITheme.tint(.red))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case let .elicitation(body):
            AgentQuestionBox(text: body)
        case let .unsupported(type):
            Text("Unsupported activity (\(type))")
                .font(.caption)
                .foregroundStyle(LinUITheme.secondaryText)
        }
    }

    private func actionRow(action: String, parameter: String, result: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(action)
                    .font(.callout.weight(.semibold))
                Text(parameter)
                    .font(.callout.monospaced())
                    .foregroundStyle(LinUITheme.secondaryText)
                    .textSelection(.enabled)
                Spacer(minLength: 4)
                // An action reports its result when it finishes.
                if result != nil {
                    Text("done")
                        .font(.caption)
                        .foregroundStyle(LinUITheme.tint(.green))
                }
            }
            if let result, !result.isEmpty {
                Text(result)
                    .font(.caption.monospaced())
                    .foregroundStyle(LinUITheme.secondaryText)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(card)
        .accessibilityElement(children: .combine)
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(LinUITheme.card)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(LinUITheme.hairline))
    }
}

/// The agent's open question: the session is awaiting input.
struct AgentQuestionBox: View {
    var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("NEEDS INPUT")
                .font(.caption2.weight(.bold))
                .foregroundStyle(LinUITheme.tint(.yellow))
            MarkdownView(document: MarkdownDocument(parsing: text), font: .callout)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LinUITheme.tint(.yellow).opacity(0.1))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(LinUITheme.tint(.yellow).opacity(0.5))
                )
        )
    }
}

/// The plan the agent published, as a checklist.
struct AgentPlanView: View {
    var steps: [LinearAgentPlanStep]
    var showsCard = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PLAN")
                .font(.caption2.weight(.bold))
                .foregroundStyle(LinUITheme.secondaryText)
                .accessibilityAddTraits(.isHeader)
            if steps.isEmpty {
                Text("No plan yet")
                    .font(.callout)
                    .foregroundStyle(LinUITheme.secondaryText)
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: symbol(for: step.status))
                        .foregroundStyle(color(for: step.status))
                        .accessibilityLabel(label(for: step.status))
                    Text(step.content)
                        .font(.callout)
                        .strikethrough(step.status == .canceled)
                        .foregroundStyle(step.status == .completed ? LinUITheme.secondaryText : Color.primary)
                }
            }
        }
        .padding(showsCard ? 10 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if showsCard {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinUITheme.card)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(LinUITheme.hairline))
            }
        }
    }

    private func symbol(for status: LinearAgentPlanStep.Status) -> String {
        switch status {
        case .completed: "checkmark.square.fill"
        case .inProgress: "square.dashed.inset.filled"
        case .pending: "square"
        case .canceled: "xmark.square"
        }
    }

    private func color(for status: LinearAgentPlanStep.Status) -> Color {
        switch status {
        case .completed: LinUITheme.tint(.green)
        case .inProgress: LinUITheme.accent
        case .pending, .canceled: LinUITheme.secondaryText
        }
    }

    private func label(for status: LinearAgentPlanStep.Status) -> String {
        switch status {
        case .completed: "Done"
        case .inProgress: "In progress"
        case .pending: "To do"
        case .canceled: "Canceled"
        }
    }
}
