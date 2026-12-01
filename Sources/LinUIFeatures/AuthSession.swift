import Foundation
import LinearAPI
import Observation

/// Which screen the app shows, driven by the `TokenStore`.
@MainActor
@Observable
public final class AuthSession {
    public enum State: Equatable, Sendable {
        /// Reading the Keychain at launch.
        case restoring
        /// Welcome screen.
        case signedOut
        case signedIn
        /// Browsing the bundled sample workspace without an account.
        case sampleWorkspace
    }

    public private(set) var state: State = .restoring
    /// One line for the welcome screen, such as why the user was signed out.
    public private(set) var notice: String?

    public let tokenStore: TokenStore

    public init(tokenStore: TokenStore) {
        self.tokenStore = tokenStore
    }

    /// Restores the saved sign-in, then follows sign-outs until cancelled.
    /// Run it from the root view's `.task`.
    public func run() async {
        do {
            let restored = try await tokenStore.restore()
            if state == .restoring || state == .signedIn {
                state = restored ? .signedIn : .signedOut
            }
        } catch {
            state = .signedOut
            notice = "LinUI couldn't read the saved sign-in from the Keychain."
        }
        for await reason in tokenStore.signOuts where reason == .refreshRejected {
            state = .signedOut
            notice = "Your Linear session ended. Sign in again."
        }
    }

    /// Sign Out also leaves the sample workspace.
    public var canSignOut: Bool {
        state == .signedIn || state == .sampleWorkspace
    }

    /// Revokes the grant at Linear, clears the Keychain item and returns to
    /// the welcome screen. With no account signed in, it only does the last.
    public func signOut() async {
        let revoked = await tokenStore.signOut()
        state = .signedOut
        notice = revoked
            ? nil
            : "Signed out on this Mac. Linear couldn't be reached to revoke the session."
    }

    public func browseSampleWorkspace() {
        notice = nil
        state = .sampleWorkspace
    }
}
