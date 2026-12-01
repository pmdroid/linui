import Foundation

/// Where a loopback redirect such as `http://localhost:8787/oauth/callback`
/// arrives: LinUI listens on `port` and answers a request for `path`.
public struct LoopbackEndpoint: Equatable, Sendable {
    public var port: UInt16
    public var path: String

    public init(port: UInt16, path: String) {
        self.port = port
        self.path = path
    }
}

/// The development sign-in: Linear redirects the browser to a listener on
/// localhost, and the listener answers with a redirect to the app scheme
/// (`com.pmdroid.linui://oauth/callback`), which the web authentication
/// session captures. The listener never reads or keeps the code itself; it
/// passes `code`, `state`, `error` and `error_description` through, like
/// `Site/linear/callback.js` does for the https callback.
public enum LoopbackRedirect {
    /// Query parameters forwarded to the app. Anything else is dropped.
    public static let forwardedParameters = ["code", "state", "error", "error_description"]

    /// The listener's port and path for an `http://` redirect URI on
    /// `localhost`, `127.0.0.1` or `[::1]`. Nil for any other redirect.
    public static func endpoint(for redirectURI: String) -> LoopbackEndpoint? {
        guard let components = URLComponents(string: redirectURI),
              components.scheme?.lowercased() == "http",
              let host = components.host?.lowercased(),
              ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        else {
            return nil
        }
        let port = components.port ?? 80
        guard let port = UInt16(exactly: port), port > 0 else {
            return nil
        }
        return LoopbackEndpoint(port: port, path: components.path.isEmpty ? "/" : components.path)
    }

    /// The app-scheme URL a callback request forwards to, or nil when the
    /// request isn't `GET <path>?…`.
    ///
    /// - Parameter requestHead: the request line and headers, as received.
    public static func forwardURL(
        forRequest requestHead: String,
        path: String,
        forwardTo target: URL = LinearRedirect.appFallback
    ) -> URL? {
        // "\r\n" is one Character, so split on newlines rather than on "\r".
        let requestLine = requestHead.split(omittingEmptySubsequences: false) { $0.isNewline }.first ?? ""
        let parts = requestLine.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET", parts[2].hasPrefix("HTTP/1."),
              let requested = URLComponents(string: String(parts[1])),
              requested.path == path
        else {
            return nil
        }
        // Forwarded byte for byte: decoding and re-encoding would turn `%2B`
        // into `+`, which reads as a space on the other side.
        let forwarded = (requested.percentEncodedQueryItems ?? [])
            .filter { forwardedParameters.contains($0.name) }
        guard !forwarded.isEmpty,
              var components = URLComponents(url: target, resolvingAgainstBaseURL: false)
        else {
            return nil
        }
        components.percentEncodedQueryItems = forwarded
        return components.url
    }

    /// The full HTTP/1.1 response for one request to the listener: a 302 to
    /// the app for the callback, 404 for anything else (such as `/favicon.ico`).
    public static func response(
        forRequest requestHead: String,
        path: String,
        forwardTo target: URL = LinearRedirect.appFallback
    ) -> Data {
        guard let location = forwardURL(forRequest: requestHead, path: path, forwardTo: target) else {
            return httpResponse(status: "404 Not Found", headers: [], body: notFoundPage)
        }
        return httpResponse(
            status: "302 Found",
            headers: [("Location", location.absoluteString)],
            body: returnPage
        )
    }

    private static func httpResponse(status: String, headers: [(String, String)], body: String) -> Data {
        let bodyData = Data(body.utf8)
        let allHeaders = headers + [
            ("Content-Type", "text/html; charset=utf-8"),
            ("Content-Length", String(bodyData.count)),
            // The Location carries the authorization code.
            ("Cache-Control", "no-store"),
            ("Referrer-Policy", "no-referrer"),
            ("Connection", "close"),
        ]
        var head = "HTTP/1.1 \(status)\r\n"
        for (name, value) in allHeaders {
            head += "\(name): \(value)\r\n"
        }
        head += "\r\n"
        return Data(head.utf8) + bodyData
    }

    private static let returnPage = """
    <!doctype html><meta charset="utf-8"><title>LinUI</title>\
    <p>Returning to LinUI. You can close this tab.</p>
    """

    private static let notFoundPage = """
    <!doctype html><meta charset="utf-8"><title>LinUI</title><p>Not found.</p>
    """
}
