import GitHubAPI
import LinUICore
import SwiftUI

/// Shows the welcome screen or the inbox, following `AuthSession`.
public struct RootView: View {
    private let session: AuthSession
    private let isAppActive: Bool
    /// GitHub sign-in, for the Reviews bucket. Absent in previews.
    @Environment(GitHubConnection.self) private var github: GitHubConnection?

    /// - Parameter isAppActive: false while another app is frontmost. The
    ///   inbox then polls on the slower background interval.
    public init(session: AuthSession, isAppActive: Bool = true) {
        self.session = session
        self.isAppActive = isAppActive
    }

    public var body: some View {
        Group {
            switch session.state {
            case .restoring:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(LinUITheme.window)
            case .signedOut:
                WelcomeView(notice: session.notice) {
                    session.browseSampleWorkspace()
                }
            case .signedIn:
                SignedInWindow(session: session, github: github, isAppActive: isAppActive)
            case .sampleWorkspace:
                MainWindow(sync: .sample(), isAppActive: isAppActive)
            }
        }
        .preferredColorScheme(.dark)
        .frame(minWidth: 960, minHeight: 640)
        .task {
            await session.run()
        }
        // Notification links (linui://inbox/<id>) go to the open window instead
        // of opening a second one. MainWindow selects the row.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
    }
}

/// The signed-in inbox, drawn from the offline cache first so a launch
/// without network still shows the last inbox and opened issues. Reading the
/// cache is local and quick; the first poll then reconciles it.
struct SignedInWindow: View {
    let session: AuthSession
    let github: GitHubConnection?
    let isAppActive: Bool

    @State private var isRestored = false
    @State private var snapshot: WorkspaceSnapshot?

    var body: some View {
        if isRestored {
            MainWindow(
                sync: .linear(
                    tokenStore: session.tokenStore,
                    initialItems: snapshot?.items ?? [],
                    cache: session.cache
                ),
                replies: .linear(tokenStore: session.tokenStore),
                issues: .linear(
                    tokenStore: session.tokenStore,
                    restored: snapshot.map { Array($0.issues.values) } ?? [],
                    cache: session.cache
                ),
                reviews: github.map { ReviewQueueSync.live(
                    github: $0.tokenStore,
                    linear: session.tokenStore
                ) },
                isAppActive: isAppActive
            )
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(LinUITheme.window)
                .task {
                    snapshot = await session.cache?.restore()
                    isRestored = true
                }
        }
    }
}

struct WelcomeView: View {
    var notice: String?
    var browseSampleWorkspace: @MainActor () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "tray.full")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(LinUITheme.accent)
            Text("Welcome to LinUI")
                .font(.largeTitle.weight(.semibold))
            Text("Your Linear inbox, one list per project.")
                .foregroundStyle(.secondary)
            if let notice {
                Label(notice, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            VStack(spacing: 10) {
                // Sign-in with Linear (OAuth + PKCE) is wired in a later change.
                Button("Sign in with Linear") {}
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(true)
                Button("Browse the sample workspace") {
                    browseSampleWorkspace()
                }
                .buttonStyle(.borderless)
            }
            .padding(.top, 8)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinUITheme.window)
    }
}

#Preview("Welcome") {
    WelcomeView(notice: "Your Linear session ended. Sign in again.") {}
}
