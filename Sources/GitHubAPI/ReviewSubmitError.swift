import Foundation

/// The verdict a submitted review carries, as GitHub's `event` names it.
public enum ReviewEvent: String, CaseIterable, Equatable, Hashable, Sendable, Codable {
    case comment = "COMMENT"
    case requestChanges = "REQUEST_CHANGES"
    case approve = "APPROVE"

    public var label: String {
        switch self {
        case .comment: "Comment"
        case .requestChanges: "Request changes"
        case .approve: "Approve"
        }
    }

    /// For the confirmation after a successful submit.
    public var doneLabel: String {
        switch self {
        case .comment: "Review submitted"
        case .requestChanges: "Changes requested"
        case .approve: "Approved"
        }
    }
}

/// Why a review was not submitted, with the text the review bar shows.
/// Drafts are kept for every one of these.
public enum ReviewSubmitError: Error, Equatable, Sendable {
    /// No GitHub account is connected, so nothing was sent.
    case notConnected
    /// 401 after the token refresh and retry.
    case unauthorized
    /// 403 or 404: the account, or the LinUI GitHub App, can't write reviews
    /// on this repository. `permissions` is GitHub's
    /// `X-Accepted-GitHub-Permissions` header when it sent one.
    case noPermission(message: String?, permissions: String?)
    case ssoRequired(URL?)
    case rateLimited(resetAt: Date?)
    /// The pull request has commits that the loaded diff doesn't show, or
    /// GitHub could not place a comment on its line.
    case staleCommit(detail: String?)
    /// GitHub refused the review (422), for example approving your own pull
    /// request.
    case rejected(String?)
    /// Checked before sending: comments on lines that are not in the diff.
    case linesNotInDiff(count: Int)
    /// Checked before sending: Request changes needs a summary.
    case summaryRequired
    /// Checked before sending: nothing to submit.
    case emptyReview
    case http(status: Int, message: String?)
    case network(String)
    case decoding(String)

    public var title: String {
        switch self {
        case .notConnected: "Connect GitHub to submit reviews"
        case .unauthorized: "GitHub sign-in expired"
        case .noPermission: "No permission to review"
        case .ssoRequired: "Single sign-on required"
        case .rateLimited: "GitHub rate limit reached"
        case .staleCommit: "The pull request changed"
        case .rejected: "GitHub didn't accept the review"
        case .linesNotInDiff: "Some comments are on lines no longer in the diff"
        case .summaryRequired: "Add a summary"
        case .emptyReview: "Nothing to submit"
        case .http: "GitHub returned an error"
        case .network: "Couldn't reach GitHub"
        case .decoding: "Unexpected response from GitHub"
        }
    }

    public var message: String {
        switch self {
        case .notConnected:
            "Reviews are submitted with your GitHub account. Connect it in Settings › Accounts, then submit again."
        case .unauthorized:
            "GitHub rejected the token. Connect GitHub again, then submit again."
        case let .noPermission(detail, permissions):
            Self.noPermissionMessage(detail: detail, permissions: permissions)
        case .ssoRequired:
            "This organization uses SAML single sign-on. Authorize your GitHub session for it, then submit again."
        case let .rateLimited(resetAt):
            Self.rateLimitMessage(resetAt)
        case let .staleCommit(detail):
            "New commits were pushed, or a comment's line is no longer part of the diff. "
                + "Reload the pull request, check where your comments landed, then submit again."
                + Self.gitHubSaid(detail)
        case let .rejected(detail):
            (detail ?? "The request was not valid.") + Self.ownPullRequestHint(detail)
        case let .linesNotInDiff(count):
            (count == 1 ? "1 comment is" : "\(count) comments are")
                + " on lines that aren't in the current diff. Copy or discard them, then submit again."
        case .summaryRequired:
            "GitHub needs a summary to request changes. Say what has to change."
        case .emptyReview:
            "Write a summary or add a comment first."
        case let .http(status, detail):
            "HTTP \(status)" + (detail.map { ": \($0)" } ?? ".")
        case let .network(detail):
            detail
        case let .decoding(detail):
            detail
        }
    }

    public var needsGitHubConnection: Bool {
        self == .notConnected || self == .unauthorized
    }

    private static func noPermissionMessage(detail: String?, permissions: String?) -> String {
        var text = "Your GitHub account can't review this pull request. The LinUI GitHub App needs "
            + "Pull requests: Read and write on this repository, and you need write access or to be "
            + "a requested reviewer."
        if let permissions {
            text += " GitHub asked for: \(permissions)."
        }
        return text + gitHubSaid(detail)
    }

    private static func rateLimitMessage(_ resetAt: Date?) -> String {
        guard let resetAt else {
            return "Wait a few minutes, then submit again."
        }
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return "Submit again after \(formatter.string(from: resetAt))."
    }

    private static func gitHubSaid(_ detail: String?) -> String {
        detail.map { "\n\nGitHub said: \($0)" } ?? ""
    }

    private static func ownPullRequestHint(_ detail: String?) -> String {
        guard detail?.lowercased().contains("your own pull request") == true else {
            return ""
        }
        return " GitHub doesn't let authors approve or request changes on their own pull request. "
            + "Submit it as a comment instead."
    }
}

extension ReviewSubmitError {
    /// Classifies a GitHub response to a review request. Nil for a 2xx status.
    init?(status: Int, headers: (String) -> String?, body: Data, now: Date) {
        guard let failure = PullRequestLoadError(status: status, headers: headers, body: body, now: now)
        else {
            return nil
        }
        switch failure {
        case .unauthorized:
            self = .unauthorized
        case let .rateLimited(resetAt):
            self = .rateLimited(resetAt: resetAt)
        case let .ssoRequired(url):
            self = .ssoRequired(url)
        case let .noAccess(message):
            self = .noPermission(message: message, permissions: headers("X-Accepted-GitHub-Permissions"))
        case let .http(422, message):
            let detail = GitHubValidationErrors.detail(body) ?? message
            if GitHubValidationErrors.isStaleLine(detail) {
                self = .staleCommit(detail: detail)
            } else {
                self = .rejected(detail)
            }
        case let .http(status, message):
            self = .http(status: status, message: message)
        case .notConnected, .network, .decoding, .notInSample:
            // A response is never classified as one of these.
            self = .http(status: status, message: PullRequestDetailsDecoder.errorMessage(body))
        }
    }

    init(transportError error: any Error) {
        if let error = error as? ReviewSubmitError {
            self = error
        } else if let error = error as? GitHubTokenStoreError, error == .notConnected {
            self = .notConnected
        } else {
            self = .network(error.localizedDescription)
        }
    }
}

/// Reads the `errors` list of GitHub's 422 body. Entries are strings, or
/// objects with a `message`, or with `code` and `field`.
enum GitHubValidationErrors {
    static func detail(_ body: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let errors = object["errors"] as? [Any]
        else {
            return nil
        }
        let parts = errors.compactMap { entry -> String? in
            if let text = entry as? String {
                return text
            }
            guard let fields = entry as? [String: Any] else {
                return nil
            }
            if let message = fields["message"] as? String {
                return message
            }
            let code = fields["code"] as? String
            let field = fields["field"] as? String
            return [field, code].compactMap(\.self).joined(separator: " ").nilIfEmpty
        }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }

    /// GitHub's wording when a comment's line or commit doesn't match the
    /// pull request: "Pull request review thread line must be part of the
    /// diff", "… could not be resolved", "commit_id is not part of the pull
    /// request".
    static func isStaleLine(_ detail: String?) -> Bool {
        guard let text = detail?.lowercased() else {
            return false
        }
        return text.contains("part of the diff")
            || text.contains("could not be resolved")
            || text.contains("commit_id")
            || text.contains("not part of the pull request")
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
