import Foundation

/// The facts a rule can match on, taken from a Linear inbox row or a GitHub
/// Reviews row. Nil and empty values mean the source doesn't know them.
public struct InboxRuleSubject: Equatable, Sendable {
    public enum Source: String, Equatable, Sendable {
        case linear
        case github
    }

    public var source: Source
    /// Linear's raw notification `type`. Nil for GitHub rows.
    public var notificationType: String?
    public var kind: NotificationKind
    public var projectIDs: Set<String>
    public var teamIDs: Set<String>
    public var actorID: String?
    public var actorIsBot: Bool
    /// Nil when the labels aren't loaded.
    public var labels: [String]?
    public var reviewRoute: ReviewRequestRoute

    public init(
        source: Source,
        notificationType: String? = nil,
        kind: NotificationKind,
        projectIDs: Set<String> = [],
        teamIDs: Set<String> = [],
        actorID: String? = nil,
        actorIsBot: Bool = false,
        labels: [String]? = nil,
        reviewRoute: ReviewRequestRoute = .unknown
    ) {
        self.source = source
        self.notificationType = notificationType
        self.kind = kind
        self.projectIDs = projectIDs
        self.teamIDs = teamIDs
        self.actorID = actorID
        self.actorIsBot = actorIsBot
        self.labels = labels
        self.reviewRoute = reviewRoute
    }

    /// A Linear inbox row.
    ///
    /// Linear's public API can't tell a team review request from a personal
    /// one (`PullRequestNotification` carries only an opaque `pullRequestId`),
    /// so the route is always `.unknown` and the built-in rule leaves these
    /// rows alone. See docs/review-requests.md, rule 3.
    public init(item: InboxItem) {
        self.init(
            source: .linear,
            notificationType: item.type,
            kind: item.kind,
            projectIDs: Set([item.projectID].compactMap(\.self)),
            teamIDs: Set([item.teamID].compactMap(\.self)),
            actorID: item.actor.id,
            actorIsBot: item.actorIsBot ?? false,
            labels: item.issueLabels?.map(\.name),
            reviewRoute: .unknown
        )
    }

    /// A row of the Reviews bucket's Review requested tab.
    public init(row: ReviewRow) {
        let pull = row.pullRequest
        self.init(
            source: .github,
            notificationType: nil,
            kind: .reviewRequested,
            projectIDs: Set(row.linkedIssues.compactMap(\.projectID)),
            actorID: pull.author.id,
            actorIsBot: pull.author.id.lowercased().hasSuffix("[bot]"),
            labels: pull.labels.map(\.name),
            reviewRoute: row.route
        )
    }
}

public extension InboxRuleConditions {
    /// Whether a row matches every condition that is set. Empty conditions
    /// match nothing.
    func matches(_ subject: InboxRuleSubject) -> Bool {
        !isEmpty && matchesWhat(subject) && matchesWhoAndWhere(subject)
    }

    /// Type, kind and review route.
    private func matchesWhat(_ subject: InboxRuleSubject) -> Bool {
        if !notificationTypes.isEmpty {
            guard let type = subject.notificationType, notificationTypes.contains(type) else {
                return false
            }
        }
        if !kinds.isEmpty, !kinds.contains(subject.kind) {
            return false
        }
        if let reviewRoute {
            // Fail open: an unclassified request is never treated as team-only
            // or as direct.
            return subject.reviewRoute != .unknown && subject.reviewRoute == reviewRoute
        }
        return true
    }

    /// Actor, project, team and labels.
    private func matchesWhoAndWhere(_ subject: InboxRuleSubject) -> Bool {
        if !actors.isEmpty {
            guard let actorID = subject.actorID, actors.contains(where: { $0.id == actorID }) else {
                return false
            }
        }
        if botActorsOnly, !subject.actorIsBot {
            return false
        }
        if !projects.isEmpty, !projects.contains(where: { subject.projectIDs.contains($0.id) }) {
            return false
        }
        if !teams.isEmpty, !teams.contains(where: { subject.teamIDs.contains($0.id) }) {
            return false
        }
        return labels.isEmpty || Self.anyLabel(labels, in: subject.labels)
    }

    private static func anyLabel(_ wanted: [String], in labels: [String]?) -> Bool {
        guard let labels else {
            return false
        }
        let have = Set(labels.map { $0.lowercased() })
        return wanted.contains { have.contains($0.lowercased()) }
    }
}

/// Rows a rule hides, and the rule that hid each one.
public struct InboxRuleOutcome: Equatable, Sendable {
    /// Row id → id of the rule that mutes it.
    public var muted: [String: String]
    /// Row id → id of the archive rule that matched it.
    public var archived: [String: String]
    /// Row id → id of the `.silence` rule that mutes it. These rows stay
    /// listed, but don't count as unread, alert, reach the menu bar or get
    /// triaged.
    public var silenced: [String: String]

    public init(
        muted: [String: String] = [:],
        archived: [String: String] = [:],
        silenced: [String: String] = [:]
    ) {
        self.muted = muted
        self.archived = archived
        self.silenced = silenced
    }

    public static let none = InboxRuleOutcome()

    /// Every row a rule hides, muted or archived.
    public var hiddenIDs: Set<String> {
        Set(muted.keys).union(archived.keys)
    }

    public func isHidden(_ id: String) -> Bool {
        muted[id] != nil || archived[id] != nil
    }

    /// Rows that must not count, alert, reach the menu bar or be triaged:
    /// hidden ones and silenced ones.
    public var quietIDs: Set<String> {
        hiddenIDs.union(silenced.keys)
    }

    public func isQuiet(_ id: String) -> Bool {
        isHidden(id) || silenced[id] != nil
    }
}

/// Runs the rules over the inbox. Rules apply in order: the first active
/// hide or archive rule that matches a row decides what happens to it. Only
/// when none matches does a `.silence` rule (the first that matches) mute
/// it, so a hidden project stays hidden even when it is muted too. Rules
/// that are off or past `expiresAt` don't apply.
///
/// `exceptions` are rows the user chose to see anyway (Muted › Show anyway).
/// No rule applies to them, while the rules keep applying to every other row.
/// A Linear row's key is its notification id, a Reviews row's key its `ReviewRow.id`.
public enum InboxRuleEngine {
    /// The first active rule that matches, `.silence` rules last.
    public static func firstMatch(
        _ subject: InboxRuleSubject,
        rules: [InboxRule],
        now: Date = Date()
    ) -> InboxRule? {
        firstHidingMatch(subject, rules: rules, now: now)
            ?? rules.first { $0.action == .silence && $0.isActive(at: now) && $0.conditions.matches(subject) }
    }

    /// The first active hide or archive rule that matches.
    public static func firstHidingMatch(
        _ subject: InboxRuleSubject,
        rules: [InboxRule],
        now: Date = Date()
    ) -> InboxRule? {
        rules.first { $0.action != .silence && $0.isActive(at: now) && $0.conditions.matches(subject) }
    }

    public static func evaluate(
        _ items: [InboxItem],
        rules: [InboxRule],
        exceptions: Set<String> = [],
        now: Date = Date()
    ) -> InboxRuleOutcome {
        guard rules.contains(where: { $0.isActive(at: now) }) else {
            return .none
        }
        var outcome = InboxRuleOutcome()
        for item in items where !exceptions.contains(item.id) {
            guard let rule = firstMatch(InboxRuleSubject(item: item), rules: rules, now: now) else {
                continue
            }
            switch rule.action {
            case .mute:
                outcome.muted[item.id] = rule.id
            case .silence:
                outcome.silenced[item.id] = rule.id
            case .archive:
                outcome.archived[item.id] = rule.id
            }
        }
        return outcome
    }

    /// The rows `rules` leave visible. Silenced rows are visible.
    public static func visible(
        _ items: [InboxItem],
        rules: [InboxRule],
        exceptions: Set<String> = [],
        now: Date = Date()
    ) -> [InboxItem] {
        let hidden = evaluate(items, rules: rules, exceptions: exceptions, now: now).hiddenIDs
        return hidden.isEmpty ? items : items.filter { !hidden.contains($0.id) }
    }

    /// Splits the Reviews bucket. Rules apply to the Review requested tab
    /// only; Authored rows are my own pull requests. GitHub rows can't be
    /// archived in Linear, so archive rules hide them like mute rules.
    ///
    /// `.silence` rules don't apply here: Reviews lists GitHub pull requests,
    /// which have no project bucket to stay listed in.
    public static func filter(
        _ queue: ReviewQueue,
        rules: [InboxRule],
        exceptions: Set<String> = [],
        now: Date = Date()
    ) -> ReviewQueueFilterResult {
        guard rules.contains(where: { $0.action != .silence && $0.isActive(at: now) }) else {
            return ReviewQueueFilterResult(visible: queue, muted: [])
        }
        var visible: [ReviewRow] = []
        var muted: [ReviewRow] = []
        var mutedBy: [ReviewRow.ID: InboxRule.ID] = [:]
        for row in queue.reviewRequested {
            if !exceptions.contains(row.id),
               let rule = firstHidingMatch(InboxRuleSubject(row: row), rules: rules, now: now)
            {
                muted.append(row)
                mutedBy[row.id] = rule.id
            } else {
                visible.append(row)
            }
        }
        return ReviewQueueFilterResult(
            visible: ReviewQueue(reviewRequested: visible, authored: queue.authored),
            muted: muted,
            mutedBy: mutedBy
        )
    }
}

/// The Reviews bucket after the rules ran.
public struct ReviewQueueFilterResult: Equatable, Sendable {
    public var visible: ReviewQueue
    /// Review requested rows a rule hid, newest first.
    public var muted: [ReviewRow]
    /// Muted row id → id of the rule that hid it.
    public var mutedBy: [ReviewRow.ID: InboxRule.ID]

    public init(visible: ReviewQueue, muted: [ReviewRow], mutedBy: [ReviewRow.ID: InboxRule.ID] = [:]) {
        self.visible = visible
        self.muted = muted
        self.mutedBy = mutedBy
    }
}
