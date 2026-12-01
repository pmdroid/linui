import Foundation
@testable import LinUIAgent
import LinUICore
import Testing

/// Settings › Agent's "What I care about right now", and learning from
/// confirmed Ignore suggestions.
@MainActor
struct TriagePreferencesTests {
    private let wish = "Ignore CODEOWNERS-only review noise. Mentions on Atlas Sync are urgent."

    // MARK: Preferences

    @Test func savedPreferencesAreSentWithTheNextTriagePrompt() async throws {
        let defaults = try freshDefaults()
        AgentPreferences(store: AgentSettingsStore(defaults: defaults)).setTriagePreferences(wish)
        // What a relaunch reads back.
        let saved = AgentPreferences(store: AgentSettingsStore(defaults: defaults))
        #expect(saved.settings.triagePreferences == wish)

        let harness = TriageHarness(items: [triageItem("a")])
        harness.triage.triagePreferences = { saved.settings.triagePreferences }
        await harness.start()

        let prompt = try #require(await harness.backend.prompts.first)
        #expect(prompt.instructions.hasPrefix(TriagePrompt.instructions))
        #expect(prompt.instructions.contains("## What the user cares about right now"))
        #expect(prompt.instructions.contains(wish))
        #expect(prompt.text.contains(wish))
        // The notifications stay data, after the preferences.
        #expect(prompt.context.map(\.title) == ["Notification a"])
    }

    @Test func anEditReachesTheNextPromptWithoutRetriaging() async throws {
        let preferences = try AgentPreferences(store: AgentSettingsStore(defaults: freshDefaults()))
        let harness = TriageHarness(items: [triageItem("a")])
        harness.triage.triagePreferences = { preferences.settings.triagePreferences }
        await harness.start()
        #expect(await harness.backend.prompts.first?.instructions == TriagePrompt.instructions)

        preferences.setTriagePreferences(wish)
        harness.triage.inboxDidChange()
        await harness.triage.waitUntilIdle()
        #expect(await harness.backend.prompts.count == 1)

        harness.inbox.applyPoll([triageItem("a"), triageItem("b", minutesAgo: 1)])
        harness.triage.inboxDidChange()
        await harness.triage.waitUntilIdle()
        let last = try #require(await harness.backend.prompts.last)
        #expect(last.context.map(\.title) == ["Notification b"])
        #expect(last.instructions.contains(wish))
    }

    @Test func blankPreferencesLeaveTheInstructionsAlone() {
        #expect(TriagePrompt.fullInstructions(preferences: "  \n ") == TriagePrompt.instructions)
        let long = String(repeating: "x", count: TriagePrompt.preferencesLimit + 50)
        let clipped = TriagePrompt.fullInstructions(preferences: long)
        #expect(clipped.contains(String(repeating: "x", count: TriagePrompt.preferencesLimit) + "…"))
        #expect(!clipped.contains(String(repeating: "x", count: TriagePrompt.preferencesLimit + 1)))
    }

    @Test func editingPreferencesDoesNotChangeTheBackendConfiguration() throws {
        var settings = AgentSettings(backend: .codexACP, isEnabled: true, acknowledgedPrivacyNote: 1)
        let before = settings.backendConfiguration
        settings.triagePreferences = wish
        #expect(settings.backendConfiguration == before)

        // Settings saved before the field existed read as empty.
        let old = Data(#"{"backend": "codexACP", "isEnabled": true, "commands": {}}"#.utf8)
        #expect(try JSONDecoder().decode(AgentSettings.self, from: old).triagePreferences.isEmpty)
    }

    // MARK: Learning from Ignore

    @Test func confirmingIgnoreSuggestionsOffersARuleButAddsNone() async throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        let suggestions = MuteRuleSuggester(rules: rules)
        // greedyAnswer marks everything Ignore.
        let harness = TriageHarness(items: (0 ..< 3).map { triageItem(
            "\($0)",
            type: "issueStatusChanged",
            minutesAgo: $0
        ) })
        harness.triage.ruleSuggestions = suggestions
        await harness.start()

        for id in ["0", "1", "2"] {
            harness.triage.choose(.markRead, for: id, replies: harness.replies) { _ in }
            await harness.triage.confirm()?.value
        }
        let offer = try #require(suggestions.offer)
        #expect(offer.origin == .repeated(count: 3, actions: [.ignored]))
        #expect(offer.pattern.scope == .team)
        #expect(offer.pattern.title == "Status changes in team ENG")
        #expect(rules.rules == InboxRule.defaults)

        suggestions.decline(offer)
        #expect(rules.rules == InboxRule.defaults)
    }

    @Test func hideSimilarOnlyOffersTheRule() async throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        let suggestions = MuteRuleSuggester(rules: rules)
        let harness = TriageHarness(items: [triageItem("a", type: "issueStatusChanged")])
        #expect(!harness.triage.canHideSimilar("a"))
        harness.triage.ruleSuggestions = suggestions
        await harness.start()

        #expect(harness.triage.canHideSimilar("a"))
        let offer = try #require(harness.triage.proposeHidingSimilar("a"))
        #expect(suggestions.offer == offer)
        #expect(rules.rules == InboxRule.defaults)
        #expect(await harness.actions.calls.isEmpty)

        let rule = try #require(suggestions.accept(offer))
        #expect(rules.rules.last == rule)
        #expect(rule.action == .mute)
        harness.inbox.setRules(rules.rules)
        #expect(harness.inbox.outline.muted.items.map(\.id) == ["a"])
    }

    @Test func nonIgnoreSuggestionsAreNotLearnedFrom() async throws {
        let rules = try InboxRules(store: InboxRuleStore(defaults: freshDefaults()))
        let suggestions = MuteRuleSuggester(rules: rules, threshold: 1)
        let harness = TriageHarness(items: [triageItem("a")]) { prompt in
            greedyAnswer(prompt).replacingOccurrences(of: #""ignore""#, with: #""soon""#)
        }
        harness.triage.ruleSuggestions = suggestions
        await harness.start()
        #expect(harness.triage.suggestion(for: "a")?.priority == .soon)
        #expect(!harness.triage.canHideSimilar("a"))

        harness.triage.choose(.markRead, for: "a", replies: harness.replies) { _ in }
        await harness.triage.confirm()?.value
        #expect(suggestions.signals.isEmpty)
        #expect(suggestions.offer == nil)
    }

    private func freshDefaults() throws -> UserDefaults {
        let suite = "TriagePreferencesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }
}
