import Foundation

/// Why the diff pane could not load a pull request, with the text it shows.
public enum PullRequestLoadError: Error, Equatable, Sendable {
    /// 401: the token was rejected.
    case unauthorized
    /// 404, or a 403 that is not a rate limit: the repository is private and
    /// this token (or no token) cannot read it, or the pull request is gone.
    /// GitHub answers 404 rather than 403 for private repositories.
    case noAccess(signedIn: Bool, message: String?)
    /// 403 with `X-GitHub-SSO`: the organization needs a SAML session first.
    case ssoRequired(URL?)
    case rateLimited(resetAt: Date?)
    case http(status: Int, message: String?)
    case network(String)
    case decoding(String)

    /// Classifies a GitHub response. Nil for a 2xx status.
    init?(
        status: Int,
        headers: (String) -> String?,
        body: Data,
        signedIn: Bool,
        now: Date
    ) {
        if (200 ..< 300).contains(status) {
            return nil
        }
        let message = PullRequestDetailsDecoder.errorMessage(body)
        if status == 401 {
            self = .unauthorized
        } else if status == 403 || status == 429,
                  let reset = Self.rateLimitReset(headers: headers, message: message, now: now)
        {
            self = .rateLimited(resetAt: reset.date)
        } else if status == 403, let sso = headers("X-GitHub-SSO") {
            self = .ssoRequired(Self.ssoURL(sso))
        } else if status == 403 || status == 404 {
            self = .noAccess(signedIn: signedIn, message: message)
        } else {
            self = .http(status: status, message: message)
        }
    }

    public var title: String {
        switch self {
        case .unauthorized:
            "GitHub sign-in expired"
        case let .noAccess(signedIn, _):
            signedIn ? "No access to this repository" : "Connect GitHub to see this pull request"
        case .ssoRequired:
            "Single sign-on required"
        case .rateLimited:
            "GitHub rate limit reached"
        case .http:
            "GitHub returned an error"
        case .network:
            "Couldn't reach GitHub"
        case .decoding:
            "Unexpected response from GitHub"
        }
    }

    public var message: String {
        switch self {
        case .unauthorized:
            return "GitHub rejected the token. Connect GitHub again, then retry."
        case let .noAccess(signedIn, detail):
            let base = signedIn
                ? "Your GitHub token can't read this repository, or the pull request no longer exists. "
                + "Check that the LinUI GitHub App is installed on the repository and has read access "
                + "to pull requests and contents."
                : "This pull request is private or doesn't exist. Public repositories load without "
                + "a GitHub account. Private ones need a connected account with access."
            return detail.map { "\(base)\n\nGitHub said: \($0)" } ?? base
        case .ssoRequired:
            return "This organization uses SAML single sign-on. Authorize your GitHub session for it, then retry."
        case let .rateLimited(resetAt):
            guard let resetAt else {
                return "Wait a few minutes, then retry."
            }
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            formatter.dateStyle = .none
            return "Retry after \(formatter.string(from: resetAt))."
        case let .http(status, detail):
            return "HTTP \(status)" + (detail.map { ": \($0)" } ?? ".")
        case let .network(detail):
            return detail
        case let .decoding(detail):
            return detail
        }
    }

    /// True for states that a sign-in or permission change fixes, as
    /// opposed to a retry.
    public var isAccessProblem: Bool {
        switch self {
        case .unauthorized, .noAccess, .ssoRequired:
            true
        default:
            false
        }
    }

    private struct Reset {
        var date: Date?
    }

    /// GitHub signals both primary and secondary rate limits with 403 or 429.
    /// `x-ratelimit-remaining: 0` (with `x-ratelimit-reset` in epoch seconds),
    /// `retry-after` (seconds), or a "rate limit" message mark them.
    private static func rateLimitReset(
        headers: (String) -> String?,
        message: String?,
        now: Date
    ) -> Reset? {
        if let retryAfter = headers("Retry-After")
            .flatMap({ TimeInterval($0.trimmingCharacters(in: .whitespaces)) })
        {
            return Reset(date: now.addingTimeInterval(retryAfter))
        }
        if headers("X-RateLimit-Remaining")?.trimmingCharacters(in: .whitespaces) == "0" {
            let reset = headers("X-RateLimit-Reset")
                .flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) }
            return Reset(date: reset.map(Date.init(timeIntervalSince1970:)))
        }
        if message?.lowercased().contains("rate limit") == true {
            return Reset(date: nil)
        }
        return nil
    }

    /// `required; url=https://github.com/orgs/acme/sso?authorization_request=…`
    private static func ssoURL(_ header: String) -> URL? {
        for part in header.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("url=") {
                return URL(string: String(trimmed.dropFirst(4)))
            }
        }
        return nil
    }
}
