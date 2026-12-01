import Foundation

/// What a matching rule does with a row.
public enum InboxRuleAction: String, Equatable, Hashable, Sendable, Codable, CaseIterable, Identifiable {
    /// Hides the row from the inbox, its unread counts, the menu bar and
    /// local notifications. Local and reversible: turning the rule off brings
    /// the row back.
    case mute
    /// Keeps the row listed in All and in its project, but leaves it out of
    /// every unread count, the menu bar, local notifications and triage.
    /// Muting a project from the sidebar makes one of these (PAS-3086).
    /// Weaker than the other actions: a row that a hide or archive rule
    /// also matches is hidden or archived, whatever the order.
    case silence
    /// Archives the row's notification group in Linear, once. The undo
    /// banner and Linear's own archive can bring it back. GitHub review rows
    /// can't be archived, so for them this hides the row like `mute`.
    case archive

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .mute:
            "Hide from inbox"
        case .silence:
            "Mute (no badges or alerts)"
        case .archive:
            "Archive in Linear"
        }
    }
}

/// How a review request reached the signed-in user (docs/review-requests.md).
public enum ReviewRequestRoute: String, Equatable, Hashable, Sendable, Codable, CaseIterable, Identifiable {
    /// I was asked personally, possibly as well as through a team.
    case direct
    /// I was asked only through a GitHub team, usually a CODEOWNERS team.
    case teamOnly
    /// Not classified: not a review request, or the source can't tell.
    case unknown

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .direct:
            "Asked me directly"
        case .teamOnly:
            "Asked only my team"
        case .unknown:
            "Unknown"
        }
    }
}

/// A project, team or actor a rule names. The name is kept for the rule
/// editor, so a rule still reads well when the inbox no longer has a row
/// from it. Matching uses only `id`.
public struct InboxRuleReference: Equatable, Hashable, Sendable, Codable, Identifiable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// What a row must look like for a rule to apply.
///
/// Every field that is set must match (and); within a field any value may
/// match (or). A rule with no conditions matches nothing, so an empty rule
/// can't hide the whole inbox. A condition the row has no data for does not
/// match, so a rule fails open: the row stays visible.
public struct InboxRuleConditions: Equatable, Hashable, Sendable, Codable {
    /// Linear's raw notification `type`, such as `issueStatusChanged`.
    public var notificationTypes: [String]
    /// LinUI's kind, such as `.statusChanged` or `.reviewRequested`. GitHub
    /// review rows are `.reviewRequested`.
    public var kinds: [NotificationKind]
    public var projects: [InboxRuleReference]
    /// Linear teams, for issue rows.
    public var teams: [InboxRuleReference]
    /// Linear users or bots by id. GitHub rows use the author's login as id.
    public var actors: [InboxRuleReference]
    /// True matches only rows sent by an integration or bot.
    public var botActorsOnly: Bool
    /// Label names, compared case-insensitively. Rows whose labels aren't
    /// loaded never match.
    public var labels: [String]
    /// `.teamOnly` for the built-in rule. `.unknown` rows never match a
    /// route condition, because they could be personal requests.
    public var reviewRoute: ReviewRequestRoute?

    public init(
        notificationTypes: [String] = [],
        kinds: [NotificationKind] = [],
        projects: [InboxRuleReference] = [],
        teams: [InboxRuleReference] = [],
        actors: [InboxRuleReference] = [],
        botActorsOnly: Bool = false,
        labels: [String] = [],
        reviewRoute: ReviewRequestRoute? = nil
    ) {
        self.notificationTypes = notificationTypes
        self.kinds = kinds
        self.projects = projects
        self.teams = teams
        self.actors = actors
        self.botActorsOnly = botActorsOnly
        self.labels = labels
        self.reviewRoute = reviewRoute
    }

    /// Reads rules saved by older or newer builds: missing fields are empty,
    /// and kinds or routes this build doesn't know are dropped.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        notificationTypes = try container.decodeIfPresent([String].self, forKey: .notificationTypes) ?? []
        kinds = try (container.decodeIfPresent([String].self, forKey: .kinds) ?? [])
            .compactMap(NotificationKind.init(rawValue:))
        projects = try container.decodeIfPresent([InboxRuleReference].self, forKey: .projects) ?? []
        teams = try container.decodeIfPresent([InboxRuleReference].self, forKey: .teams) ?? []
        actors = try container.decodeIfPresent([InboxRuleReference].self, forKey: .actors) ?? []
        botActorsOnly = try container.decodeIfPresent(Bool.self, forKey: .botActorsOnly) ?? false
        labels = try container.decodeIfPresent([String].self, forKey: .labels) ?? []
        reviewRoute = try container.decodeIfPresent(String.self, forKey: .reviewRoute)
            .flatMap(ReviewRequestRoute.init(rawValue:))
    }

    /// True when no condition is set. Such a rule matches nothing.
    public var isEmpty: Bool {
        notificationTypes.isEmpty && kinds.isEmpty && projects.isEmpty && teams.isEmpty
            && actors.isEmpty && !botActorsOnly && labels.isEmpty && reviewRoute == nil
    }
}

/// One local mute or archive rule.
public struct InboxRule: Equatable, Hashable, Sendable, Codable, Identifiable {
    public var id: String
    public var name: String
    public var isEnabled: Bool
    public var action: InboxRuleAction
    public var conditions: InboxRuleConditions
    /// When the rule ends on its own, as for a project muted for an hour.
    /// Nil keeps it until it is turned off or deleted. `InboxRules` deletes
    /// a rule once this passes, and until then the engine skips it.
    public var expiresAt: Date?

    public init(
        id: String = UUID().uuidString,
        name: String,
        isEnabled: Bool = true,
        action: InboxRuleAction = .mute,
        conditions: InboxRuleConditions,
        expiresAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.action = action
        self.conditions = conditions
        self.expiresAt = expiresAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        // An action this build doesn't know falls back to the reversible one.
        action = try container.decodeIfPresent(String.self, forKey: .action)
            .flatMap(InboxRuleAction.init(rawValue:)) ?? .mute
        conditions = try container.decodeIfPresent(InboxRuleConditions.self, forKey: .conditions)
            ?? InboxRuleConditions()
        expiresAt = try container.decodeIfPresent(Date.self, forKey: .expiresAt)
    }

    /// Whether the rule applies at `now`: on, and not expired.
    public func isActive(at now: Date) -> Bool {
        isEnabled && !isExpired(at: now)
    }

    public func isExpired(at now: Date) -> Bool {
        expiresAt.map { $0 <= now } ?? false
    }

    /// True for rules LinUI ships. They can be edited and turned off, but not deleted.
    public var isBuiltIn: Bool {
        Self.builtInIDs.contains(id)
    }

    public static let teamReviewRequestsID = "builtin.team-review-requests"

    /// The first built-in rule (PAS-3046): hide review requests that reached
    /// me only through a GitHub team or CODEOWNERS. A request that also names
    /// me personally is `.direct` and stays, and so does any request that
    /// can't be classified.
    public static let teamReviewRequests = InboxRule(
        id: teamReviewRequestsID,
        name: "Team and CODEOWNERS review requests",
        isEnabled: true,
        action: .mute,
        conditions: InboxRuleConditions(kinds: [.reviewRequested], reviewRoute: .teamOnly)
    )

    public static let builtIns: [InboxRule] = [teamReviewRequests]
    public static let builtInIDs: Set<String> = Set(builtIns.map(\.id))

    /// The rules a new account starts with.
    public static let defaults: [InboxRule] = builtIns
}
