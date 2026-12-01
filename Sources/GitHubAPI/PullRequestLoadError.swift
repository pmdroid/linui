import Foundation

/// Why the diff pane could not load a pull request, with the text it shows.
public enum PullRequestLoadError: Error, Equatable, Sendable {
    /// No GitHub account is connected, so nothing was sent.
    case notConnected
    /// 401 after the token refresh and retry: GitHub rejected the token.
    case unauthorized
    /// 404, or a 403 that is not a rate limit: the token cannot read the
    /// repository, or the pull request is gone. GitHub answers 404 rather
    /// than 403 for private repositories.
    case noAccess(message: String?)
    /// 403 with `X-GitHub-SSO`: the organization needs a SAML session first.
    case ssoRequired(URL?)
    case rateLimited(resetAt: Date?)
    case http(status: Int, message: String?)
    case network(String)
    case decoding(String)
    /// The sample workspace has a diff for one pull request only.
    case notInSample

    /// Classifies a GitHub response. Nil for a 2xx status.
    init?(
        status: Int,
        headers: (String) -> String?,
        body: Data,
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
            self = .noAccess(message: message)
        } else {
            self = .http(status: status, message: message)
        }
    }

    public var title: String {
        switch self {
        case .notConnected:
            "Connect GitHub to see this pull request"
        case .unauthorized:
            "GitHub sign-in expired"
        case .noAccess:
            "No access to this repository"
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
        case .notInSample:
            "Not in the sample workspace"
        }
    }

    public var message: String {
        switch self {
        case .notConnected:
            return "LinUI reads pull requests with your GitHub account. "
                + "Connect it to load the files and review comments."
        case .unauthorized:
            return "GitHub rejected the token. Connect GitHub again, then retry."
        case let .noAccess(detail):
            let base = "Your GitHub account can't read this repository, or the pull request no longer exists. "
                + "Check that the LinUI GitHub App is installed on the repository and has read access "
                + "to pull requests and contents."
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
        case .notInSample:
            return "The sample workspace has a diff for \(SamplePullRequest.ref.key) (ARC-482) only."
        }
    }

    /// True for states that a sign-in or permission change fixes, as
    /// opposed to a retry.
    public var isAccessProblem: Bool {
        switch self {
        case .notConnected, .unauthorized, .noAccess, .ssoRequired:
            true
        default:
            false
        }
    }

    /// True when connecting GitHub (again) is the fix, so the pane shows the
    /// connect prompt.
    public var needsGitHubConnection: Bool {
        self == .notConnected || self == .unauthorized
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
