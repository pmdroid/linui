import Foundation
@testable import LinUIAgent
import LinUICore
import Testing

@MainActor
struct AgentSettingsTests {
    @Test func theAgentIsOffByDefault() throws {
        let preferences = try AgentPreferences(store: AgentSettingsStore(defaults: freshDefaults()))
        #expect(preferences.settings == AgentSettings())
        #expect(preferences.settings.backend == .codexACP)
        #expect(!preferences.settings.isEnabled)
        #expect(!preferences.settings.isActive)
        #expect(AgentBackends.make(for: preferences.settings) == nil)
    }

    @Test func enablingNeedsThePrivacyAcknowledgement() throws {
        let preferences = try AgentPreferences(store: AgentSettingsStore(defaults: freshDefaults()))
        preferences.enable(acknowledgingPrivacyNote: false)
        #expect(!preferences.settings.isEnabled)

        preferences.enable(acknowledgingPrivacyNote: true)
        #expect(preferences.settings.isActive)
        #expect(preferences.settings.acknowledgedPrivacyNote == AgentPrivacyNote.version)

        preferences.disable()
        #expect(!preferences.settings.isActive)
        // Turning it back on doesn't ask again for the same note.
        preferences.enable(acknowledgingPrivacyNote: false)
        #expect(preferences.settings.isActive)
    }

    @Test func anOlderAcknowledgementDoesNotCount() {
        let settings = AgentSettings(isEnabled: true, acknowledgedPrivacyNote: AgentPrivacyNote.version - 1)
        #expect(!settings.hasAcknowledgedPrivacyNote)
        #expect(!settings.isActive)
    }

    @Test func settingsPersistPerAccount() throws {
        let defaults = try freshDefaults()
        let first = AgentPreferences(store: AgentSettingsStore(defaults: defaults))
        first.claim(userID: "user-1")
        first.setBinaryPath("/opt/homebrew/bin/codex-acp", for: .codexACP)
        first.setExtraArguments("--model 'gpt 5'", for: .codexACP)
        first.enable(acknowledgingPrivacyNote: true)

        let relaunched = AgentPreferences(store: AgentSettingsStore(defaults: defaults))
        #expect(relaunched.userID == "user-1")
        #expect(relaunched.settings.isActive)
        #expect(relaunched.settings.command.binaryPath == "/opt/homebrew/bin/codex-acp")
        #expect(relaunched.settings.command.arguments == ["--model", "gpt 5"])

        relaunched.claim(userID: "user-2")
        #expect(relaunched.settings == AgentSettings())
        let saved = try #require(AgentSettingsStore(defaults: defaults).load())
        #expect(saved.userID == "user-2")
        #expect(!saved.settings.isEnabled)
        #expect(saved.settings.acknowledgedPrivacyNote == nil)

        // Back in user-1's workspace, its settings are back.
        relaunched.claim(userID: "user-1")
        #expect(relaunched.settings.isActive)
        #expect(relaunched.settings.command.binaryPath == "/opt/homebrew/bin/codex-acp")
    }

    @Test func launchingRemovesRetiredTriageDataFromEveryAccount() throws {
        let defaults = try freshDefaults()
        let store = AgentSettingsStore(defaults: defaults)
        let activeKey = AgentSettingsStore.key
        let stashedKey = store.stash.key(for: "user-2")
        let archivedSettings = """
        {"version":1,"userID":"user-1","settings":{
            "backend":"codex-acp","isEnabled":true,"acknowledgedPrivacyNote":\(AgentPrivacyNote.version),
            "keepsSessionDiffs":true,"triagePreferences":"Old instructions"
        }}
        """
        defaults.set(Data(archivedSettings.utf8), forKey: activeKey)
        defaults.set(
            Data(archivedSettings.replacingOccurrences(of: "user-1", with: "user-2").utf8),
            forKey: stashedKey
        )
        defaults.set(Data(), forKey: "account.triage")
        defaults.set(Data(), forKey: "account.triage.user-2")
        defaults.set("keep", forKey: "account.ruleSuggestions")

        for _ in 0 ..< 2 {
            let preferences = AgentPreferences(store: store)
            #expect(preferences.userID == "user-1")
            #expect(preferences.settings.isActive)
            #expect(preferences.settings.keepsSessionDiffs)
            #expect(defaults.object(forKey: "account.triage") == nil)
            #expect(defaults.object(forKey: "account.triage.user-2") == nil)
            #expect(defaults.string(forKey: "account.ruleSuggestions") == "keep")
            for key in [activeKey, stashedKey] {
                let payload = try #require(defaults.data(forKey: key))
                let snapshot = try #require(JSONSerialization.jsonObject(with: payload) as? [String: Any])
                let settings = try #require(snapshot["settings"] as? [String: Any])
                #expect(settings["triagePreferences"] == nil)
                #expect(settings["isEnabled"] as? Bool == true)
            }
        }
        let preferences = AgentPreferences(store: store)
        preferences.claim(userID: "user-2")
        #expect(preferences.settings.isActive)
    }

    @Test func legacyTriageJobsStillDecode() throws {
        let json = #"{"kind":"triage","notificationCount":8}"#
        let job = try JSONDecoder().decode(AgentJob.self, from: Data(json.utf8))
        #expect(job.kind == .triage)
        #expect(job.title == "Triage · 8 notifications")
    }

    @Test func settingsChosenBeforeTheAccountLoadsAreKept() throws {
        let preferences = try AgentPreferences(store: AgentSettingsStore(defaults: freshDefaults()))
        preferences.setBinaryPath("~/bin/codex-acp", for: .codexACP)
        preferences.claim(userID: "user-1")
        #expect(preferences.settings.command.binaryPath == "~/bin/codex-acp")
    }

    @Test func signOutDeletesTheSettings() throws {
        let defaults = try freshDefaults()
        let preferences = AgentPreferences(store: AgentSettingsStore(defaults: defaults))
        preferences.claim(userID: "user-1")
        preferences.enable(acknowledgingPrivacyNote: true)
        #expect(LocalAccountData(directories: []).isAccountKey(AgentSettingsStore.key))

        LocalAccountData(directories: []).purge(defaults: defaults)
        preferences.reset()
        #expect(AgentSettingsStore(defaults: defaults).load() == nil)
        #expect(AgentPreferences(store: AgentSettingsStore(defaults: defaults)).settings == AgentSettings())
    }

    @Test func pathsAreKeptPerBackend() throws {
        let preferences = try AgentPreferences(store: AgentSettingsStore(defaults: freshDefaults()))
        preferences.setBinaryPath("/usr/local/bin/codex-acp", for: .codexACP)
        preferences.select(.claudeCodeACP)
        #expect(preferences.settings.command.binaryPath == "")
        #expect(preferences.settings.command.resolvedCommand(for: .claudeCodeACP) == "claude-code-acp")
        // Later backends can be picked, but don't run yet.
        preferences.enable(acknowledgingPrivacyNote: true)
        #expect(!preferences.settings.isActive)
        preferences.select(.codexACP)
        #expect(preferences.settings.command.resolvedCommand(for: .codexACP) == "/usr/local/bin/codex-acp")
        #expect(preferences.settings.isActive)
    }

    @Test func settingsFromANewerBuildFallBackToTheDefaultBackend() throws {
        let json = #"{"backend":"future-agent","isEnabled":true,"acknowledgedPrivacyNote":1}"#
        let settings = try JSONDecoder().decode(AgentSettings.self, from: Data(json.utf8))
        #expect(settings.backend == .codexACP)
        #expect(settings.isEnabled)
        #expect(settings.commands.isEmpty)
    }

    @Test(arguments: [
        ("", [String]()),
        ("--model gpt-5", ["--model", "gpt-5"]),
        ("  -c   'model=\"o3\"'  ", ["-c", "model=\"o3\""]),
        (#"--name "two words" a\ b ''"#, ["--name", "two words", "a b", ""]),
    ])
    func extraArgumentsSplitLikeAShell(line: String, expected: [String]) {
        #expect(CommandLineArguments.split(line) == expected)
    }

    @Test func theLocatorLooksBeyondTheAppsPath() {
        let home = "/Users/pascal"
        let installed = "\(home)/.npm-global/bin/codex-acp"
        let locator = AgentBinaryLocator(
            environment: ["PATH": "/usr/bin:/bin"],
            homeDirectory: home,
            isExecutable: { $0 == installed },
            exists: { $0 == installed }
        )
        #expect(locator.searchDirectories.prefix(4) == [
            "/usr/bin",
            "/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
        ])
        let lookup = locator.locate("codex-acp", installHint: AgentBackendKind.codexACP.installHint)
        #expect(lookup.path == installed)
        #expect(lookup.problem == nil)
        #expect(locator.locate("~/.npm-global/bin/codex-acp").path == installed)
        #expect(locator.childPath(forBinaryAt: installed).hasPrefix("\(home)/.npm-global/bin:/usr/bin:/bin:"))
    }

    @Test func settingsReportWhetherTheBinaryWasFound() {
        let locator = AgentBinaryLocator(
            environment: ["PATH": "/usr/local/bin"],
            homeDirectory: "/Users/pascal",
            isExecutable: { $0 == "/usr/local/bin/codex-acp" },
            exists: { _ in false }
        )
        let found = AgentBackends.lookup(for: AgentSettings(), locator: locator)
        #expect(found?.status == .found("/usr/local/bin/codex-acp"))

        let custom = AgentSettings(commands: ["codex-acp": AgentCommand(binaryPath: "/opt/codex/codex-acp")])
        let missing = AgentBackends.lookup(for: custom, locator: locator)
        #expect(missing?.status == .notFound)
        #expect(missing?.problem?.hasPrefix("There is no agent at /opt/codex/codex-acp.") == true)
        #expect(AgentBackends.lookup(for: AgentSettings(backend: .onDevice), locator: locator) == nil)
    }

    @Test func thePrivacyNoteNamesWhatIsSent() {
        let note = AgentPrivacyNote.text
        for phrase in [
            "linked issue", "review comments", "CI check results", "commit messages",
            "diff (the changed code)", "OpenAI",
        ] {
            #expect(note.contains(phrase))
        }
    }

    /// Settings › Agent shows the summary with the full note collapsed
    /// below it (PAS-3081), so the summary must keep the parts that matter.
    @Test func thePrivacySummaryKeepsTheEssentials() {
        let summary = AgentPrivacyNote.summary
        for phrase in [
            "linked issue details",
            "pull request diffs",
            "never gets your tokens",
            "OpenAI",
        ] {
            #expect(summary.contains(phrase))
        }
        #expect(summary.count < AgentPrivacyNote.text.count / 2)
    }

    private func freshDefaults() throws -> UserDefaults {
        let suite = "AgentSettingsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }
}
