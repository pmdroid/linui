import AuthenticationServices
import LinearAPI
import SwiftUI

@MainActor
extension WebAuthenticationSession {
    /// Opens Linear's authorize page in the system's web authentication
    /// session and returns the URL that ended it.
    ///
    /// - https redirect (release): on macOS 14.4 and iOS 17.4 the session
    ///   captures the redirect to the callback host itself, which needs the
    ///   associated domain in the app's entitlements. Earlier systems wait
    ///   for the app scheme, which `Site/linear/callback.js` forwards to.
    /// - loopback redirect (development): the localhost listener forwards to
    ///   the app scheme, and the session captures that.
    ///
    /// A closed window throws `LinearSignInError.cancelled`.
    func linearCallback(for authorization: LinearAuthorization) async throws -> URL {
        do {
            if #available(macOS 14.4, iOS 17.4, *) {
                let callback: ASWebAuthenticationSession.Callback = switch authorization.route {
                case let .https(host, path):
                    .https(host: host, path: path)
                case let .customScheme(scheme):
                    .customScheme(scheme)
                }
                return try await authenticate(
                    using: authorization.url,
                    callback: callback,
                    preferredBrowserSession: nil,
                    additionalHeaderFields: [:]
                )
            }
            // Before 14.4 the session can only wait for a custom scheme; an
            // https reply reaches it through the callback page's forward.
            let scheme = switch authorization.route {
            case .https:
                authorization.appCallback.scheme ?? LinearRedirect.appScheme
            case let .customScheme(scheme):
                scheme
            }
            return try await authenticate(
                using: authorization.url,
                callbackURLScheme: scheme,
                preferredBrowserSession: nil
            )
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            throw LinearSignInError.cancelled
        }
    }
}
