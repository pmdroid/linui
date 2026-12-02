import LinUICore
import SwiftUI

/// The issue's properties, shown in the window's inspector column.
struct IssueInspectorView<AgentContent: View>: View {
    var detail: IssueDetail
    @ViewBuilder var agentContent: () -> AgentContent

    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Properties")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                property("Status") {
                    HStack(spacing: 6) {
                        StateDot(color: detail.stateColor, type: detail.stateType)
                        Text(detail.stateName)
                    }
                }
                property("Priority") {
                    HStack(spacing: 6) {
                        PriorityIcon(priority: detail.priority)
                        Text(detail.priorityLabel ?? "No priority")
                    }
                }
                property("Assignee") {
                    if let assignee = detail.assignee {
                        HStack(spacing: 6) {
                            AvatarView(person: assignee, size: 18)
                            Text(assignee.displayName)
                        }
                    } else {
                        placeholder("Unassigned")
                    }
                }
                agentContent()
                property("Labels") {
                    labelChips
                }
                property("Project") {
                    optionalText(detail.projectName, placeholder: "No project")
                }
                property("Cycle") {
                    optionalText(detail.cycle?.displayName, placeholder: "No cycle")
                }
                property("Due date") {
                    optionalText(detail.dueDate.map(DueDateFormat.display), placeholder: "No due date")
                }
                property("Branch") {
                    branchName
                }
                Divider()
                    .overlay(LinUITheme.hairline)
                Button {
                    openURL(detail.url)
                } label: {
                    Label("Open in Linear", systemImage: "arrow.up.right.square")
                }
                .help(detail.url.absoluteString)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(LinUITheme.sidebar)
    }

    @ViewBuilder
    private var labelChips: some View {
        if detail.labels.isEmpty {
            placeholder("No labels")
        } else {
            FlowLayout(spacing: 4) {
                ForEach(detail.labels) { label in
                    ChipView(title: label.name, tint: Color(hex: label.color) ?? LinUITheme.accent)
                }
            }
        }
    }

    @ViewBuilder
    private var branchName: some View {
        if detail.branchName.isEmpty {
            placeholder("No branch")
        } else {
            Text(detail.branchName)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .help("Select to copy the git branch name")
        }
    }

    private func property(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            value()
                .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func optionalText(_ value: String?, placeholder text: String) -> some View {
        if let value {
            Text(value)
        } else {
            placeholder(text)
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.tertiary)
    }
}
