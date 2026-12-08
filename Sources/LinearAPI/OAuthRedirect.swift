import Foundation

/// The signed app as Apple sees it. The AASA file in `Site/` lists
/// `"\(teamID).\(bundleID)"`, and `App/Info.plist` carries `bundleID`.
public enum AppIdentity {
    public static let bundleID = "com.pmdroid.linui"
    public static let agentsBundleID = "com.pmdroid.linui.agents"
    /// Apple Developer Team ID that signs LinUI.
    public static let teamID = "W363QN58YY"
    public static var applicationIdentifier: String {
        "\(teamID).\(bundleID)"
    }
}

/// Redirect URIs registered on the Linear OAuth application.
///
/// Linear accepts only absolute http(s) redirect URIs, so production sign-in
/// returns to a static page on `callbackHost` (see `Site/`). Both URIs must be
/// listed on the Linear OAuth app exactly as written here. To move the
/// callback to another domain, follow "Changing the callback domain" in the
/// README.
public enum LinearRedirect {
    /// Host that serves `Site/`. It appears in the AASA association, the
    /// entitlements file, and the production redirect URI.
    public static let callbackHost = "linui.example.com"
    public static let callbackPath = "/linear/callback"
    public static let production = staticURL("https://\(callbackHost)\(callbackPath)")

    /// Loopback redirect for local development builds.
    public static let developmentPort = 8787
    public static let developmentPath = "/oauth/callback"
    public static let development = staticURL("http://localhost:\(developmentPort)\(developmentPath)")

    /// Custom scheme the callback page forwards `code` and `state` to when the
    /// web authentication session did not capture the https redirect itself.
    public static let appScheme = AppIdentity.bundleID
    public static let appFallback = staticURL("\(appScheme)://oauth/callback")
    public static let agentsFallback = staticURL("\(AppIdentity.agentsBundleID)://oauth/callback")
}
