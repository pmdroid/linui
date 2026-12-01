import LinUICore
import SwiftUI

/// The sheet that adds or edits one rule: a name, what it does, and the
/// conditions a notification must meet.
struct InboxRuleEditor: View {
    let isNew: Bool
    let catalog: InboxRuleCatalog
    let onSave: (InboxRule, Bool) -> Void
    @State private var rule: InboxRule
    @State private var newLabel = ""
    @Environment(\.dismiss) private var dismiss

    init(draft: InboxRuleDraft, catalog: InboxRuleCatalog, onSave: @escaping (InboxRule, Bool) -> Void) {
        isNew = draft.isNew
        self.catalog = catalog
        self.onSave = onSave
        _rule = State(initialValue: draft.rule)
    }

    var body: some View {
        NavigationStack {
            form
                .navigationTitle(isNew ? "New Rule" : "Edit Rule")
                .toolbar {
                    toolbarButtons
                }
        }
        .frame(minWidth: 460, minHeight: 520)
    }

    private var form: some View {
        Form {
            Section {
                TextField("Name", text: $rule.name, prompt: Text("Rule name"))
                Picker("Action", selection: $rule.action) {
                    ForEach(InboxRuleAction.allCases) { (action: InboxRuleAction) in
                        Text(action.title).tag(action)
                    }
                }
                Toggle("Enabled", isOn: $rule.isEnabled)
                if !rule.isBuiltIn {
                    Toggle("Ends automatically", isOn: endsBinding)
                    if let expiresAt = rule.expiresAt {
                        DatePicker(
                            "Ends",
                            selection: Binding(get: { expiresAt }, set: { rule.expiresAt = $0 }),
                            in: Date()...
                        )
                    }
                }
            } footer: {
                Text(actionNote)
                    .foregroundStyle(.secondary)
            }
            InboxRuleConditionsForm(conditions: $rule.conditions, catalog: catalog, newLabel: $newLabel)
            if rule.isBuiltIn {
                Section {
                    Text(Self.builtInNote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("About this rule")
                }
            }
        }
        .formStyle(.grouped)
    }

    @ToolbarContentBuilder
    private var toolbarButtons: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") {
                dismiss()
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Save") {
                save()
            }
            .disabled(rule.conditions.isEmpty)
        }
    }

    /// An unnamed rule is named after its conditions.
    private func save() {
        var saved = rule
        saved.name = saved.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if saved.name.isEmpty {
            saved.name = saved.conditions.summary
        }
        onSave(saved, isNew)
        dismiss()
    }

    /// A rule that ends is deleted when its time comes, like a project
    /// muted for an hour from the sidebar.
    private var endsBinding: Binding<Bool> {
        Binding(
            get: { rule.expiresAt != nil },
            set: { ends in
                rule.expiresAt = ends ? SnoozePreset.tomorrow.date(from: Date()) : nil
            }
        )
    }

    private var actionNote: String {
        switch rule.action {
        case .mute:
            "Matching notifications are hidden on this device. Turn the rule off to bring them back."
        case .silence:
            "Matching notifications stay listed in All and in their project, but don't count as "
                + "unread, don't alert, and stay out of the menu bar and triage. Muting a project "
                + "from the sidebar makes one of these."
        case .archive:
            "Matching notifications are archived in Linear once. Undo brings them back, and so does "
                + "Linear's archive. Pull requests in Reviews are hidden instead."
        }
    }

    static let builtInNote = "Hides GitHub review requests that reached you only through a team or "
        + "CODEOWNERS. A request that also names you stays, and so does any request LinUI can't "
        + "classify. This works in Reviews. Linear's inbox doesn't say whether a review request "
        + "came through a team, so Linear rows stay visible: to stop them at the source, turn off "
        + "Linear › Settings › Account › Code & reviews › GitHub team review requests."
}

/// The "Match" sections of the rule editor. Each list matches any of its
/// values; a notification must match every list that isn't empty.
struct InboxRuleConditionsForm: View {
    @Binding var conditions: InboxRuleConditions
    let catalog: InboxRuleCatalog
    @Binding var newLabel: String

    var body: some View {
        Section {
            RuleValueList(
                title: "Notification type",
                values: $conditions.notificationTypes,
                options: catalog.notificationTypes,
                label: { $0 }
            )
            RuleValueList(
                title: "Kind",
                values: $conditions.kinds,
                options: NotificationKind.allCases,
                label: { $0.title }
            )
            Picker("Review request", selection: $conditions.reviewRoute) {
                Text("Any").tag(ReviewRequestRoute?.none)
                Text(ReviewRequestRoute.teamOnly.title).tag(ReviewRequestRoute?.some(.teamOnly))
                Text(ReviewRequestRoute.direct.title).tag(ReviewRequestRoute?.some(.direct))
            }
        } header: {
            Text("What")
        }
        Section {
            RuleValueList(
                title: "Actor",
                values: $conditions.actors,
                options: catalog.actors,
                label: \.name
            )
            Toggle("Only bots and integrations", isOn: $conditions.botActorsOnly)
        } header: {
            Text("From")
        }
        Section {
            RuleValueList(
                title: "Project",
                values: $conditions.projects,
                options: catalog.projects,
                label: \.name
            )
            RuleValueList(title: "Team", values: $conditions.teams, options: catalog.teams, label: \.name)
            RuleValueList(title: "Label", values: $conditions.labels, options: catalog.labels, label: { $0 })
            HStack {
                TextField("Other label", text: $newLabel)
                Button("Add") {
                    addLabel()
                }
                .disabled(newLabel.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("Where")
        } footer: {
            Text("Labels match the issue's labels in Linear or the pull request's labels on GitHub.")
                .foregroundStyle(.secondary)
        }
    }

    private func addLabel() {
        let label = newLabel.trimmingCharacters(in: .whitespaces)
        newLabel = ""
        guard !label.isEmpty,
              !conditions.labels.contains(where: { $0.caseInsensitiveCompare(label) == .orderedSame })
        else {
            return
        }
        conditions.labels.append(label)
    }
}

/// The chosen values of one condition, each removable, and a menu to add
/// one of the remaining options.
struct RuleValueList<Value: Hashable>: View {
    let title: String
    @Binding var values: [Value]
    let options: [Value]
    let label: (Value) -> String

    var body: some View {
        LabeledContent(title) {
            Menu(values.isEmpty ? "Any" : "Add") {
                ForEach(remaining, id: \.self) { (option: Value) in
                    Button(label(option)) {
                        values.append(option)
                    }
                }
            }
            .fixedSize()
            .disabled(remaining.isEmpty)
        }
        ForEach(values, id: \.self) { (value: Value) in
            HStack {
                Text(label(value))
                    .padding(.leading, 12)
                Spacer()
                Button {
                    values.removeAll { $0 == value }
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove \(label(value))")
            }
        }
    }

    private var remaining: [Value] {
        options.filter { !values.contains($0) }
    }
}
