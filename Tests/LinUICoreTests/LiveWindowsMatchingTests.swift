import Foundation
import LinUICore
import Testing

/// Settings › Experimental › Live windows: the defaults and which running app
/// and window a watched app refers to (PAS-3085). No ScreenCaptureKit, no
/// display, no Screen Recording permission.
///
/// On the main actor like the controller tests, so their UserDefaults
/// suites aren't written from several threads at once (corelibs on Linux).
@MainActor
struct LiveWindowsMatchingTests {
    private func makeDefaults() throws -> UserDefaults {
        let name = "LiveWindowsMatchingTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private let chrome = LiveRunningApp(
        pid: 10,
        bundleID: "com.google.Chrome",
        name: "Google Chrome",
        isRegular: true
    )
    private let chromeHelper = LiveRunningApp(
        pid: 11,
        bundleID: "com.google.Chrome.helper",
        name: "Google Chrome Helper",
        isRegular: false
    )
    private let grok = LiveRunningApp(
        pid: 20,
        bundleID: "ai.example.grokbot",
        name: "Grok Bot",
        isRegular: true
    )
    private let finder = LiveRunningApp(
        pid: 30,
        bundleID: "com.apple.finder",
        name: "Finder",
        isRegular: true
    )

    // MARK: Settings

    @Test
    func switchIsOffByDefault() throws {
        let defaults = try makeDefaults()
        #expect(LiveWindowsSettings.enabledDefault == false)
        #expect(LiveWindowsSettings.isEnabled(in: defaults) == false)
        #expect(LiveWindowsSettings(defaults: defaults).isEnabled == false)
        #expect(LiveWindowsSettings.enabledKey == "experimental.liveWindows.enabled")
    }

    @Test
    func watchesChromeAndGrokBotByDefault() throws {
        let settings = try LiveWindowsSettings(defaults: makeDefaults())
        #expect(settings.apps == [WatchedApp.chrome, WatchedApp.grokBot])
        #expect(WatchedApp.chrome.bundleID == "com.google.Chrome")
        // Grok Bot's bundle id is found at runtime, never guessed.
        #expect(WatchedApp.grokBot.bundleID == nil)
        #expect(WatchedApp.grokBot.name == "Grok Bot")
        #expect(settings.isPanelExpanded)
        #expect(settings.permissionRequested == false)
    }

    @Test
    func savesTheSwitchAppsAndPicks() throws {
        let defaults = try makeDefaults()
        let settings = LiveWindowsSettings(defaults: defaults)
        settings.isEnabled = true
        let slack = WatchedApp(id: "slack", name: "Slack", bundleID: "com.tinyspeck.slackmacgap")
        settings.apps = [WatchedApp.chrome, slack]
        settings.windowPicks = ["chrome": LiveWindowPick(windowID: 7, title: "PR #1287")]
        settings.appChoices = ["grok-bot": LiveAppChoice(pid: 20, bundleID: "ai.example.grokbot")]

        let reread = LiveWindowsSettings(defaults: defaults)
        #expect(reread.isEnabled)
        #expect(reread.apps == [WatchedApp.chrome, slack])
        #expect(reread.windowPicks["chrome"]?.windowID == 7)
        #expect(reread.appChoices["grok-bot"]?.pid == 20)
    }

    @Test
    func trimsAndDropsEmptyFields() {
        let app = WatchedApp(name: "  Grok Bot ", bundleID: "  ")
        #expect(app.name == "Grok Bot")
        #expect(app.bundleID == nil)
        #expect(WatchedApp(name: " ", bundleID: nil).isEmpty)
        #expect(WatchedApp(name: "", bundleID: "com.example.app").title == "com.example.app")
    }

    // MARK: App matching

    @Test
    func matchesChromeByBundleID() {
        let running = [finder, chromeHelper, chrome, grok]
        #expect(LiveAppMatcher.match(WatchedApp.chrome, in: running) == .running(chrome))
        let uppercased = LiveRunningApp(
            pid: 12,
            bundleID: "COM.GOOGLE.CHROME",
            name: "Chrome",
            isRegular: true
        )
        #expect(LiveAppMatcher.match(WatchedApp.chrome, in: [uppercased]) == .running(uppercased))
    }

    @Test
    func matchesGrokBotByNameWithWhateverBundleIDItHas() {
        #expect(LiveAppMatcher.match(WatchedApp.grokBot, in: [chrome, grok, finder]) == .running(grok))
        let spelledTogether = LiveRunningApp(
            pid: 21,
            bundleID: "com.other.id",
            name: "GrokBot",
            isRegular: true
        )
        #expect(LiveAppMatcher.match(WatchedApp.grokBot, in: [spelledTogether]) == .running(spelledTogether))
        let noBundle = LiveRunningApp(pid: 22, bundleID: nil, name: "grok bot", isRegular: true)
        #expect(LiveAppMatcher.match(WatchedApp.grokBot, in: [noBundle]) == .running(noBundle))
    }

    @Test
    func noMatchIsNotRunning() {
        #expect(LiveAppMatcher.match(WatchedApp.chrome, in: [finder, grok]) == .notRunning)
        #expect(LiveAppMatcher.match(WatchedApp.grokBot, in: [finder, chrome]) == .notRunning)
        #expect(LiveAppMatcher.match(WatchedApp.grokBot, in: []) == .notRunning)
        // A name that only contains the watched one doesn't match.
        let grokHelper = LiveRunningApp(pid: 23, bundleID: nil, name: "Grok Bot Helper", isRegular: true)
        #expect(LiveAppMatcher.match(WatchedApp.grokBot, in: [grokHelper]) == .notRunning)
    }

    @Test
    func matchesConfiguredExtrasByBundleIDOrName() {
        let byBundle = WatchedApp(name: "", bundleID: "com.apple.finder")
        let byName = WatchedApp(name: "finder")
        #expect(LiveAppMatcher.match(byBundle, in: [chrome, finder]) == .running(finder))
        #expect(LiveAppMatcher.match(byName, in: [chrome, finder]) == .running(finder))
        // A bundle id no running app has falls back to the name.
        let renamed = WatchedApp(name: "Finder", bundleID: "com.example.gone")
        #expect(LiveAppMatcher.match(renamed, in: [finder]) == .running(finder))
        #expect(LiveAppMatcher.match(WatchedApp(name: "", bundleID: nil), in: [finder]) == .notRunning)
    }

    @Test
    func prefersARegularAppOverABackgroundOne() {
        let background = LiveRunningApp(
            pid: 40,
            bundleID: "ai.example.grokbot.agent",
            name: "Grok Bot",
            isRegular: false
        )
        #expect(LiveAppMatcher.match(WatchedApp.grokBot, in: [background, grok]) == .running(grok))
        // Only background ones: still shown.
        #expect(LiveAppMatcher.match(WatchedApp.grokBot, in: [background]) == .running(background))
    }

    @Test
    func severalRegularMatchesAskUntilOneIsPicked() {
        let other = LiveRunningApp(pid: 41, bundleID: "com.other.grok", name: "Grok Bot", isRegular: true)
        #expect(LiveAppMatcher.match(WatchedApp.grokBot, in: [other, grok]) == .ambiguous([grok, other]))
        let byPid = LiveAppChoice(pid: 41, bundleID: nil)
        #expect(LiveAppMatcher.match(WatchedApp.grokBot, in: [other, grok], chosen: byPid) == .running(other))
        // After a relaunch the pid is new; the bundle id still decides.
        let byBundle = LiveAppChoice(pid: 999, bundleID: "ai.example.grokbot")
        #expect(LiveAppMatcher
            .match(WatchedApp.grokBot, in: [other, grok], chosen: byBundle) == .running(grok))
    }

    // MARK: Windows

    private func window(
        _ id: UInt32,
        _ title: String,
        onScreen: Bool = true,
        pid: Int32 = 10,
        layer: Int = 0
    ) -> LiveWindowInfo {
        LiveWindowInfo(
            id: id,
            pid: pid,
            title: title,
            isOnScreen: onScreen,
            width: 1200,
            height: 800,
            layer: layer
        )
    }

    @Test
    func choosesTheOnlyWindowAndIgnoresOtherAppsAndOverlays() {
        let main = window(1, "PR #1287")
        let overlay = window(2, "", layer: 25)
        let tiny = LiveWindowInfo(id: 3, pid: 10, title: "", isOnScreen: true, width: 20, height: 20)
        let otherApp = window(4, "Grok", pid: 20)
        #expect(LiveWindowChooser
            .choose(from: [overlay, tiny, otherApp, main], pid: 10, pick: nil) == .window(main))
    }

    @Test
    func severalWindowsNeedAPickAndThePickIsRemembered() {
        let first = window(1, "Inbox")
        let second = window(2, "PR #1287")
        #expect(LiveWindowChooser.choose(from: [second, first], pid: 10, pick: nil)
            == .choose([first, second], pickClosed: false))
        let pick = LiveWindowPick(second)
        #expect(LiveWindowChooser.choose(from: [first, second], pid: 10, pick: pick) == .window(second))
        // The app relaunched: new ids, same title.
        let relaunched = window(9, "PR #1287")
        #expect(LiveWindowChooser
            .choose(from: [first, relaunched], pid: 10, pick: pick) == .window(relaunched))
    }

    @Test
    func minimizedAndClosedWindows() {
        let minimized = window(1, "PR #1287", onScreen: false)
        let pick = LiveWindowPick(minimized)
        #expect(LiveWindowChooser.choose(from: [minimized, window(2, "Other")], pid: 10, pick: pick)
            == .minimized(minimized))
        #expect(LiveWindowChooser.choose(from: [minimized], pid: 10, pick: nil) == .minimized(minimized))
        #expect(LiveWindowChooser.choose(from: [], pid: 10, pick: pick) == .none(pickClosed: true))
        #expect(LiveWindowChooser.choose(from: [], pid: 10, pick: nil) == .none(pickClosed: false))
        let left = [window(3, "A"), window(4, "B")]
        #expect(LiveWindowChooser.choose(from: left, pid: 10, pick: pick) == .choose(left, pickClosed: true))
    }

    // MARK: Capture size

    @Test
    func fitsTheWindowIntoTheTileAtScreenScale() {
        let size = LivePixelSize.fitting(
            windowWidth: 1600,
            windowHeight: 1000,
            boxWidth: 400,
            boxHeight: 400,
            scale: 2
        )
        #expect(size == LivePixelSize(width: 800, height: 500))
    }

    @Test
    func neverCapturesLargerThanTheWindowOrTheCap() {
        let small = LivePixelSize.fitting(
            windowWidth: 300,
            windowHeight: 200,
            boxWidth: 900,
            boxHeight: 900,
            scale: 2
        )
        #expect(small == LivePixelSize(width: 600, height: 400))
        let huge = LivePixelSize.fitting(
            windowWidth: 6000,
            windowHeight: 3000,
            boxWidth: 6000,
            boxHeight: 3000,
            scale: 2
        )
        #expect(huge.width == LivePixelSize.maxSide)
        #expect(huge.height == LivePixelSize.maxSide / 2)
    }

    @Test
    func smallSizeChangesKeepTheStream() {
        let size = LivePixelSize(width: 800, height: 500)
        #expect(!size.differsNoticeably(from: LivePixelSize(width: 780, height: 490)))
        #expect(size.differsNoticeably(from: LivePixelSize(width: 600, height: 500)))
    }
}
