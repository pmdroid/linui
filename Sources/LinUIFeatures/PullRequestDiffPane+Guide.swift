import GitHubAPI
import LinUIAgent
import SwiftUI

/// The review pane's tabs. The Guide is the grouped story of the change;
/// the Diff lists every file.
enum ReviewPaneTab: String, CaseIterable, Identifiable {
    case guide
    case diff

    var id: Self {
        self
    }

    var label: String {
        switch self {
        case .guide: "Guide"
        case .diff: "Diff"
        }
    }
}

/// How the Diff tab orders files: in the Guide's sections, or by path as
/// GitHub lists them.
enum DiffGrouping: String, CaseIterable, Identifiable {
    case grouped
    case byFile

    var id: Self {
        self
    }

    var label: String {
        switch self {
        case .grouped: "Grouped"
        case .byFile: "By file"
        }
    }
}

/// What the Guide follows: the loaded diff, the agent settings, and
/// whether the Guide or the Grouped diff is on screen.
struct GuideTrigger: Equatable {
    var diff: PullRequestDiff?
    var settings: AgentSettings
    var wantsGuide: Bool
}

/// The Guide tab and the Diff tab's grouping.
extension PullRequestDiffPane {
    var tabPicker: some View {
        Picker("Review view", selection: $tab) {
            ForEach(ReviewPaneTab.allCases) { (tab: ReviewPaneTab) in
                Text(tab.label).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Guide: the change in ordered groups. Diff: every changed file.")
        .accessibilityLabel("Guide or Diff")
    }

    /// Picking an order on the Guide tab shows the Diff, which it orders.
    var groupingPicker: some View {
        Picker("Diff order", selection: Binding(
            get: { grouping },
            set: { (order: DiffGrouping) in
                grouping = order
                tab = .diff
            }
        )) {
            ForEach(DiffGrouping.allCases) { (order: DiffGrouping) in
                Text(order.label).tag(order)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Order the Diff tab by the Guide's sections, or by file")
        .accessibilityLabel("Grouped or by file")
    }

    /// The signed-in account's agent settings; off without them.
    var agentSettings: AgentSettings {
        agentPreferences?.settings ?? AgentSettings()
    }

    var guideTrigger: GuideTrigger {
        GuideTrigger(
            diff: model.diff,
            settings: agentSettings,
            wantsGuide: tab == .guide || grouping == .grouped
        )
    }

    func updateGuide() {
        let trigger = guideTrigger
        guide.update(diff: trigger.diff, settings: trigger.settings, autoStart: trigger.wantsGuide)
    }

    /// The Guide's sections for the Diff tab, when it is grouped and there
    /// is a Guide.
    var diffGroups: [GuideDiffGroup]? {
        guard grouping == .grouped else {
            return nil
        }
        return guide.outline?.diffGroups
    }

    /// Why Grouped lists files by path for now.
    var groupingUnavailableNote: String? {
        guard grouping == .grouped, guide.outline == nil else {
            return nil
        }
        switch guide.phase {
        case .generating:
            return "Grouping by the Guide's sections once the guide is ready. Files by path until then."
        case .agentOff:
            return "Grouped uses the Guide's sections, and the agent is off. Files are listed by path."
        case .failed:
            return "The guide couldn't be made, so files are listed by path."
        case .waitingForDiff, .lookingUp, .idle, .ready:
            return "Grouped uses the Guide's sections. Files are listed by path until there is a guide."
        }
    }

    func guideTab(_ diff: PullRequestDiff) -> some View {
        GuideTabView(
            guide: guide,
            diff: diff,
            layout: layout,
            agent: agentPreferences,
            showInDiff: { (fileID: PullRequestFileDiff.ID) in
                selectedFileID = fileID
                tab = .diff
            },
            showDiff: {
                tab = .diff
            }
        )
    }
}

/// What the review suggestion follows: the loaded diff, the agent
/// settings, and the Guide for the loaded head.
struct SuggestionTrigger: Equatable {
    var diff: PullRequestDiff?
    var settings: AgentSettings
    var guide: Guide?
    var waitForGuide: Bool
}

/// The review suggestion card's inputs.
extension PullRequestDiffPane {
    var suggestionTrigger: SuggestionTrigger {
        // Only a Guide made for the loaded head describes this code.
        let current = guide.isStale ? nil : guide.generated?.guide
        return SuggestionTrigger(
            diff: model.diff,
            settings: agentSettings,
            guide: current,
            // The suggestion waits for a Guide that is on its way.
            waitForGuide: current == nil && guide.isBusy
        )
    }

    func updateSuggestion() {
        let trigger = suggestionTrigger
        suggestion.update(
            diff: trigger.diff,
            settings: trigger.settings,
            guide: trigger.guide,
            waitForGuide: trigger.waitForGuide
        )
    }
}
