import Foundation
import GitHubAPI
import LinearAPI
import LinUICore
import LinUIFeatures
import SwiftUI

/// The app on every platform. SwiftPM builds it as the macOS executable; the
/// Xcode project from `iOS/project.yml` builds it for iPhone and iPad.
/// AppKit pieces (menu bar, Dock, activation) are in `MacAppSupport.swift`,
/// background refresh in `AppRefreshScheduler.swift`.
@main
struct LinUIApp: App {
    #if os(macOS)
        @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif
    /// Linear agent sessions for the Agent sessions panel (⌥⌘A), the
    /// toolbar indicator, the menu bar and the issue chip.
    @State private var agentSessions: AgentSessionsCenter
    @State private var inbox: AppInbox
    @State private var github: GitHubConnection
    @State private var notifier: InboxNotifier
    #if os(macOS)
        /// Settings › Experimental › Live windows. Off by default; until it is
        /// on, nothing touches ScreenCaptureKit or asks for Accessibility.
        @State private var liveWindows: LiveWindowsController
        @State private var liveFrames: LiveWindowFrames
        /// Every link clicked in a LinUI window: Chrome and the panel, or the
        /// default browser (Settings › Experimental).
        @State private var linkOpener: LinkOpener
        @State private var liveOverlays: LiveOverlayPanels
    #endif
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let config = Self.oauthConfig()
        let client = OAuthTokenClient(
            clientID: config.linearClientID,
            transport: URLSessionTransport()
        )
        // One token store and offline cache per Linear workspace. Their tokens
        // and the GitHub credential share one Keychain item, read once.
        let grants = LinearWorkspaceGrants(vault: KeychainTokenVault(), client: client)
        let workspaces = LinearWorkspaces(grants: grants, caches: SwiftDataWorkspaceCaches())
        // PKCE with the public client ID; the token exchange sends no secret.
        // Linear's authorize page chooses the workspace; the grant is saved
        // under it next to the others.
        let signIn = LinearSignIn(config: config, tokenClient: client, grants: grants)
        let session = AuthSession(workspaces: workspaces, signIn: signIn)
        let githubClient = GitHubAuthClient(clientID: config.githubClientID, transport: URLSessionTransport())
        let githubStore = GitHubTokenStore(
            persistence: KeychainGitHubCredentialPersistence(),
            client: githubClient
        )
        let github = GitHubConnection(client: githubClient, tokenStore: githubStore)
        _github = State(initialValue: github)
        // GitHub state is app-wide: the main window and Settings both show it.
        Task { await github.run() }

        // Created here, before launch finishes, so the notification delegate
        // is in place when a banner click is what launched the app.
        let notifier = InboxNotifier { url in
            Self.openInboxLink(url)
        }
        _notifier = State(initialValue: notifier)
        Task { await notifier.start() }

        // Sign-in restore, polling and token refresh start here rather than in
        // the window, so they keep running after the window closes, and an iOS
        // background refresh launch has an inbox to poll.
        let inbox = AppInbox(session: session, notifier: notifier, githubConnection: github)
        let agentSessions = AgentSessionsCenter(session: session, localRuns: inbox.agentRuns)
        agentSessions.start()
        _agentSessions = State(initialValue: agentSessions)
        inbox.start()
        #if os(macOS)
            let frames = LiveWindowFrames()
            let liveWindows = LiveWindowsController(
                backend: ScreenCaptureBackend(frames: frames),
                input: LiveInputPoster()
            )
            let overlays = LiveOverlayPanels(liveWindows: liveWindows, frames: frames)
            _liveFrames = State(initialValue: frames)
            _liveWindows = State(initialValue: liveWindows)
            let linkOpener = LinkOpener(liveWindows: liveWindows)
            _linkOpener = State(initialValue: linkOpener)
            AgentSessionsPanelHost.install(center: agentSessions, inbox: inbox, linkOpener: linkOpener)
            _liveOverlays = State(initialValue: overlays)
            // After launch: popped-out pictures open their overlays again.
            Task { @MainActor in
                overlays.start()
            }
            AppActivityObserver.shared.observe(inbox, liveWindows: liveWindows)
        #endif
        _inbox = State(initialValue: inbox)
    }

    var body: some Scene {
        WindowGroup {
            RootView(inbox: inbox)
                .environment(agentSessions)
                .environment(github)
                .environment(notifier)
            #if os(macOS)
                .environment(liveWindows)
                .environment(liveFrames)
                .linkOpener(linkOpener)
                .environment(\.liveInputLayer, .appKit)
                .environment(\.livePictureLayer, .metal)
                .onAppear {
                    MainWindowScene.didOpen()
                }
                .onDisappear {
                    MainWindowScene.didClose()
                }
                .environment(\.debugExport, DebugExportPanel.actions(for: inbox))
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .appSettings) {
                Button(inbox.session.signOutCommandTitle) {
                    Task { await inbox.session.performSignOutCommand() }
                }
                .disabled(!inbox.session.canSignOut)
            }
            InboxCommands()
            InboxActionCommands()
            AgentSessionsCommands(center: agentSessions)
            CommandGroup(after: .help) {
                LiveInputProbeCommand()
                Button("Export Debug Bundle…") {
                    DebugExportPanel.export(inbox: inbox, itemIDs: nil)
                }
                .disabled(!inbox.canExportDebugData)
            }
            LiveWindowsCommands(liveWindows: liveWindows)
        }
        #else
        .commands {
            // iPad with a hardware keyboard: the same shortcuts as on the Mac.
            InboxCommands()
            InboxActionCommands()
        }
        .onChange(of: scenePhase, initial: true) { (_: ScenePhase, phase: ScenePhase) in
            // On iOS the scene phase is the app's activity: polls run on the
            // fast interval while LinUI is on screen.
            inbox.setAppActive(phase == .active)
            if phase == .background {
                AppRefreshScheduler.submit(earliest: inbox.nextBackgroundRefreshDate())
            }
        }
        .backgroundTask(.appRefresh(BackgroundRefreshPolicy.taskIdentifier)) { [inbox] in
            // iOS gives the task about 30 seconds and cancels it after that;
            // a cancelled request counts as a failed poll.
            let next = await inbox.refreshInBackground()
            AppRefreshScheduler.submit(earliest: next)
        }
        #endif

        #if os(macOS)
            // Open in Window opens an inline review here. Reviewing happens
            // inline in the issue's Review tab and the Reviews pane.
            WindowGroup("Pull Request", for: PullRequestWindowRequest.self) { $request in
                if let request {
                    PullRequestWindow(request: request)
                        .environment(github)
                        .environment(inbox)
                        .linkOpener(linkOpener)
                        // Counted like inbox windows, so LinUI keeps its Dock
                        // icon while a diff is open.
                        .onAppear {
                            MainWindowScene.didOpen()
                        }
                        .onDisappear {
                            MainWindowScene.didClose()
                        }
                }
            }
            .defaultSize(width: 1280, height: 860)
            // linui:// links go to the inbox window, never here.
            .handlesExternalEvents(matching: [])

            MenuBarExtra {
                MenuBarContent(inbox: inbox, agentSessions: agentSessions)
                    .linkOpener(linkOpener)
            } label: {
                MenuBarLabel(inbox: inbox)
            }
            .menuBarExtraStyle(.window)

            Window("Live Input Diagnostics", id: LiveInputProbePanel.windowID) {
                LiveInputProbePanel(appFrames: liveFrames)
            }

            Settings {
                SettingsView(session: inbox.session)
                    .environment(github)
                    .environment(notifier)
                    .environment(inbox)
                    .environment(liveWindows)
                    .linkOpener(linkOpener)
                    .settingsWindowSizing()
            }
            // The window takes its min, ideal and max height from the
            // content, which caps it to the screen (SettingsWindowSizing).
            .windowResizability(.contentSize)
        #endif
    }

    /// Opens a `linui://inbox[/<id>]` link from a notification. On macOS it
    /// brings a window forward, creating one if every window is closed. On
    /// iOS the scene's `onOpenURL` gets it.
    @MainActor
    private static func openInboxLink(_ url: URL) {
        #if os(macOS)
            MainWindowScene.open(url)
        #else
            AppLinks.open(url)
        #endif
    }

    /// `Scripts/build.sh` copies `Config/oauth.json` into the app bundle when
    /// it exists, which points a local build at other OAuth apps. Without it
    /// the app uses the registered LinUI Linear app (`OAuthClientConfig.bundled`).
    private static func oauthConfig() -> OAuthClientConfig {
        guard let url = Bundle.main.url(forResource: "oauth", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let config = try? OAuthClientConfig.load(from: data)
        else {
            return .bundled
        }
        return config
    }
}
