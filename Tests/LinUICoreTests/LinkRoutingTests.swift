import Foundation
import LinUICore
import Testing

struct LinkRoutingTests {
    private let github = URL(string: "https://github.com/pmdroid/linui/pull/12")!
    private let linearIssue = URL(string: "https://linear.app/kyku/issue/PAS-3091/open-clicked-links")!
    private let inboxLink = InboxDeepLink.url(itemID: "abc")
    private let systemSettings =
        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!

    private func state(
        experiment: Bool = true,
        setting: Bool = true,
        chrome: Bool = true
    ) -> LinkRoutingState {
        LinkRoutingState(liveWindowsOn: experiment, opensLinksInChrome: setting, chromeInstalled: chrome)
    }

    @Test
    func experimentAndSettingOnOpenWebLinksInChrome() throws {
        #expect(LinkRouter.destination(for: github, state: state()) == .embeddedChrome)
        let plainHTTP = try #require(URL(string: "http://example.com/a"))
        #expect(LinkRouter.destination(for: plainHTTP, state: state()) == .embeddedChrome)
    }

    @Test
    func experimentOffLeavesTheDefaultBrowser() {
        let off = state(experiment: false)
        #expect(LinkRouter.destination(for: github, state: off) == .system)
        #expect(LinkRouter.destination(for: github, state: off, modifiers: .option) == .system)
        #expect(LinkRouter
            .destination(for: github, state: state(experiment: false, setting: false)) == .system)
    }

    @Test
    func settingOffLeavesTheDefaultBrowserUnlessOptionClicked() {
        let off = state(setting: false)
        #expect(LinkRouter.destination(for: github, state: off) == .system)
        #expect(LinkRouter.destination(for: github, state: off, modifiers: .option) == .embeddedChrome)
    }

    @Test
    func commandClickAlwaysUsesTheDefaultBrowser() {
        #expect(LinkRouter.destination(for: github, state: state(), modifiers: .command) == .system)
        #expect(LinkRouter
            .destination(for: github, state: state(), modifiers: [.command, .option]) == .system)
        #expect(LinkRouter.destination(
            for: github,
            state: state(setting: false),
            modifiers: [.command, .option]
        ) == .system)
    }

    @Test
    func missingChromeFallsBackToTheDefaultBrowser() {
        let noChrome = state(chrome: false)
        #expect(LinkRouter.destination(for: github, state: noChrome) == .system)
        #expect(LinkRouter.destination(for: github, state: noChrome, modifiers: .option) == .system)
    }

    @Test
    func inboxLinksAndSystemSettingsNeverGoToChrome() throws {
        for url in try [
            inboxLink,
            InboxDeepLink.url(itemID: nil),
            systemSettings,
            #require(URL(string: "mailto:a@b.c")),
        ] {
            #expect(LinkRouter.destination(for: url, state: state()) == .system)
            #expect(LinkRouter.destination(for: url, state: state(), modifiers: .option) == .system)
        }
        #expect(try LinkRouter.isWebLink(#require(URL(string: "https:///nohost"))) == false)
    }

    @Test
    func linearLinksOpenInChromeLikeAnyWebLink() {
        // LinUI has no in-app page for a linear.app URL.
        #expect(LinkRouter.destination(for: linearIssue, state: state()) == .embeddedChrome)
        #expect(LinkRouter.destination(for: linearIssue, state: state(setting: false)) == .system)
    }

    @Test
    func theSettingIsOnByDefaultAndRemembered() throws {
        let name = "LinkRoutingTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let settings = LiveWindowsSettings(defaults: defaults)
        #expect(settings.opensLinksInChrome)
        settings.opensLinksInChrome = false
        #expect(LiveWindowsSettings(defaults: defaults).opensLinksInChrome == false)
        #expect(defaults.object(forKey: LiveWindowsSettings.opensLinksInChromeKey) as? Bool == false)
    }
}

struct LinkWindowFinderTests {
    private func window(_ id: UInt32, _ title: String, onScreen: Bool = true) -> LiveWindowInfo {
        LiveWindowInfo(id: id, pid: 10, title: title, isOnScreen: onScreen, width: 1200, height: 800)
    }

    @Test
    func aNewWindowWinsOverATitleChange() {
        let before = [window(1, "A"), window(2, "B")]
        let after = [window(1, "A changed"), window(3, "New"), window(2, "B")]
        #expect(LinkWindowFinder.window(before: before, after: after)?.id == 3)
    }

    @Test
    func theWindowWhoseActiveTabChangedHasTheLink() {
        let before = [window(1, "A"), window(2, "B")]
        let after = [window(1, "A"), window(2, "GitHub PR")]
        #expect(LinkWindowFinder.window(before: before, after: after)?.id == 2)
    }

    @Test
    func nothingChangedOrOffScreenFindsNothing() {
        let before = [window(1, "A")]
        #expect(LinkWindowFinder.window(before: before, after: before) == nil)
        #expect(LinkWindowFinder.window(
            before: before,
            after: [window(1, "A"), window(4, "X", onScreen: false)]
        ) == nil)
        #expect(LinkWindowFinder.window(before: [], after: []) == nil)
    }
}
