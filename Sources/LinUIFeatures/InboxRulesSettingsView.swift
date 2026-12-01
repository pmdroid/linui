import LinUICore
import SwiftUI

/// Settings › Filters: the account's mute and archive rules. The app puts
/// its `AppInbox` in the environment; without one (previews) this shows a
/// placeholder.
struct FiltersSettingsTab: View {
    @Environment(AppInbox.self) private var inbox: AppInbox?

    var body: some View {
        if let inbox {
            InboxRulesSettingsView(rules: inbox.rules, items: inbox.controller?.items ?? [])
        } else {
            Text("Filters are not set up in this window.")
                .foregroundStyle(.secondary)
                .padding()
        }
    }
}

/// Lists the rules in the order they apply, with a switch for each. Rules
/// can be added, edited, deleted (except built-in ones) and reordered by
/// dragging or with Move Up / Move Down.
struct InboxRulesSettingsView: View {
    let rules: InboxRules
    /// The inbox rows, for the editor's choices of projects, teams and people.
    let items: [InboxItem]
    @State private var selection: InboxRule.ID?
    @State private var draft: InboxRuleDraft?

    var body: some View {
        Form {
            Section {
                ruleList
                buttons
            } header: {
                Text("Rules")
            } footer: {
                Text("Rules run on \(LinUIPlatform.deviceName) before anything is shown. The first "
                    + "rule that matches a notification decides; mute rules apply only when no hide "
                    + "or archive rule does. Hidden and muted notifications don't count as unread and "
                    + "don't alert. Right-click a project in the sidebar to mute or hide it.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(item: $draft) { (draft: InboxRuleDraft) in
            InboxRuleEditor(
                draft: draft,
                catalog: InboxRuleCatalog(items: items, including: draft.rule),
                onSave: save
            )
        }
    }

    private var ruleList: some View {
        List(selection: $selection) {
            ForEach(rules.rules) { (rule: InboxRule) in
                InboxRuleRow(rule: rule, isEnabled: enabledBinding(for: rule.id))
                    .tag(rule.id)
                    .contextMenu {
                        menuItems(for: rule)
                    }
            }
            .onMove { (offsets: IndexSet, destination: Int) in
                rules.move(fromOffsets: offsets, toOffset: destination)
            }
        }
        .frame(minHeight: 180)
    }

    private var buttons: some View {
        HStack {
            Button("Add Rule…") {
                draft = InboxRuleDraft(
                    rule: InboxRule(name: "", conditions: InboxRuleConditions()),
                    isNew: true
                )
            }
            Spacer()
            Button("Edit…") {
                edit(selection)
            }
            .disabled(selection == nil)
            Button("Delete", role: .destructive) {
                if let selection {
                    rules.delete(id: selection)
                }
            }
            .disabled(selectedRule == nil || selectedRule?.isBuiltIn == true)
        }
    }

    @ViewBuilder
    private func menuItems(for rule: InboxRule) -> some View {
        Button("Edit…") {
            edit(rule.id)
        }
        Button("Move Up") {
            rules.move(id: rule.id, by: -1)
        }
        .disabled(rules.rules.first?.id == rule.id)
        Button("Move Down") {
            rules.move(id: rule.id, by: 1)
        }
        .disabled(rules.rules.last?.id == rule.id)
        if rule.isBuiltIn {
            Button("Restore Default") {
                rules.restoreBuiltIn(id: rule.id)
            }
        } else {
            Divider()
            Button("Delete", role: .destructive) {
                rules.delete(id: rule.id)
            }
        }
    }

    private var selectedRule: InboxRule? {
        selection.flatMap { rules.rule(id: $0) }
    }

    private func edit(_ id: InboxRule.ID?) {
        guard let id, let rule = rules.rule(id: id) else {
            return
        }
        draft = InboxRuleDraft(rule: rule, isNew: false)
    }

    private func save(_ rule: InboxRule, isNew: Bool) {
        if isNew {
            rules.add(rule)
        } else {
            rules.update(rule)
        }
        selection = rule.id
    }

    private func enabledBinding(for id: InboxRule.ID) -> Binding<Bool> {
        Binding(
            get: { rules.rule(id: id)?.isEnabled ?? false },
            set: { rules.setEnabled($0, id: id) }
        )
    }
}

/// One rule in the list: its switch, name, conditions and action.
struct InboxRuleRow: View {
    let rule: InboxRule
    @Binding var isEnabled: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Toggle("Enabled", isOn: $isEnabled)
                .labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(rule.name.isEmpty ? "Untitled rule" : rule.name)
                    if rule.isBuiltIn {
                        Text("Built-in")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(LinUITheme.card, in: Capsule())
                    }
                }
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .opacity(rule.isEnabled ? 1 : 0.6)
    }

    /// "Mute (no badges or alerts): Atlas · Ends 14:00".
    private var caption: String {
        let what = "\(rule.action.title): \(rule.conditions.summary)"
        guard let end = rule.expiresAt else {
            return what
        }
        return "\(what) · Ends \(end.formatted(date: .abbreviated, time: .shortened))"
    }
}

/// A rule being added or edited in the sheet.
struct InboxRuleDraft: Identifiable {
    var rule: InboxRule
    var isNew: Bool

    var id: String {
        rule.id
    }
}

#Preview("Filters") {
    InboxRulesSettingsView(rules: InboxRules(), items: SampleWorkspace.items)
        .frame(width: 480, height: 400)
}
