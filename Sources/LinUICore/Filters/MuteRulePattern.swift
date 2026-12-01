import Foundation

/// One kind of notification from one place: what a suggested mute rule
/// hides. "Status changes in Atlas Sync", "Comments from Linear Bot",
/// "Review requests in team ENG".
public struct MuteRulePattern: Equatable, Hashable, Sendable, Codable {
    /// Which of the row's facts besides its kind the rule names.
    public enum Scope: String, Equatable, Hashable, Sendable, Codable {
        case project
        case team
        case actor
    }

    /// LinUI's kind of the rows. Rows of an unknown kind use `notificationType`.
    public var kind: NotificationKind
    /// Linear's raw `type`, only for `.unknown` rows.
    public var notificationType: String?
    public var scope: Scope
    public var reference: InboxRuleReference

    public init(
        kind: NotificationKind,
        notificationType: String? = nil,
        scope: Scope,
        reference: InboxRuleReference
    ) {
        self.kind = kind
        self.notificationType = notificationType
        self.scope = scope
        self.reference = reference
    }

    /// Identifies the pattern when counting and remembering answers. Names
    /// can change, so only the reference's id is in it.
    public var key: String {
        [kind.rawValue, notificationType ?? "", scope.rawValue, reference.id].joined(separator: "|")
    }

    /// The patterns a row belongs to, the one a rule should name first: a
    /// bot's notifications by the bot, then by project, team, and person.
    public static func candidates(for item: InboxItem) -> [MuteRulePattern] {
        let actor = item.actor.id.isEmpty ? nil : InboxRuleReference(
            id: item.actor.id,
            name: item.actor.displayName
        )
        let isBot = item.actorIsBot == true
        var scopes: [(Scope, InboxRuleReference)] = []
        if isBot, let actor {
            scopes.append((.actor, actor))
        }
        if let id = item.projectID, !id.isEmpty {
            scopes.append((.project, InboxRuleReference(id: id, name: item.projectName ?? id)))
        }
        if let id = item.teamID, !id.isEmpty {
            scopes.append((.team, InboxRuleReference(id: id, name: item.teamName ?? item.teamKey ?? id)))
        }
        if !isBot, let actor {
            scopes.append((.actor, actor))
        }
        let type = item.kind == .unknown && !item.type.isEmpty ? item.type : nil
        return scopes.map { scope, reference in
            MuteRulePattern(kind: item.kind, notificationType: type, scope: scope, reference: reference)
        }
    }

    /// What the suggested rule matches: the kind (or raw type) and the one
    /// project, team or actor.
    public var conditions: InboxRuleConditions {
        var conditions = InboxRuleConditions()
        if let notificationType {
            conditions.notificationTypes = [notificationType]
        } else {
            conditions.kinds = [kind]
        }
        switch scope {
        case .project:
            conditions.projects = [reference]
        case .team:
            conditions.teams = [reference]
        case .actor:
            conditions.actors = [reference]
        }
        return conditions
    }

    /// A row with exactly the pattern's facts, to ask whether an existing
    /// rule already hides rows like these.
    var subject: InboxRuleSubject {
        InboxRuleSubject(
            source: .linear,
            notificationType: notificationType,
            kind: kind,
            projectIDs: scope == .project ? [reference.id] : [],
            teamIDs: scope == .team ? [reference.id] : [],
            actorID: scope == .actor ? reference.id : nil
        )
    }

    /// The rows as a noun phrase: "Status changes", "“issueFoo” notifications".
    public var what: String {
        notificationType.map { "“\($0)” notifications" } ?? kind.title
    }

    /// The place: "in Atlas Sync", "in team ENG", "from Maya Chen".
    public var place: String {
        switch scope {
        case .project: "in \(reference.name)"
        case .team: "in team \(reference.name)"
        case .actor: "from \(reference.name)"
        }
    }

    /// The suggested rule's name, such as "Status changes in Atlas Sync".
    public var title: String {
        "\(what) \(place)"
    }

    /// `title` for the middle of a sentence.
    public var phrase: String {
        let lowered = notificationType == nil ? kind.title.lowercased() : what
        return "\(lowered) \(place)"
    }
}

/// A standing mute rule LinUI offers. Nothing changes until the user
/// accepts it (`MuteRuleSuggester.accept`).
public struct MuteRuleOffer: Equatable, Sendable, Identifiable {
    public enum Origin: Equatable, Sendable {
        /// The user archived or ignored `count` rows like these (rows about
        /// the same issue count once).
        case repeated(count: Int, actions: Set<MuteRuleSignal.Action>)
        /// The user asked from an agent suggestion that marked a row Ignore.
        case agent(itemTitle: String)
    }

    public var pattern: MuteRulePattern
    public var origin: Origin

    public init(pattern: MuteRulePattern, origin: Origin) {
        self.pattern = pattern
        self.origin = origin
    }

    public var id: String {
        pattern.key
    }

    public var title: String {
        "Hide these from now on?"
    }

    public var message: String {
        let why: String
        switch origin {
        case let .repeated(count, actions):
            let verb = if actions == [.archived] {
                "archived"
            } else if actions == [.ignored] {
                "applied the agent’s Ignore suggestion to"
            } else {
                "archived or ignored"
            }
            why = "You \(verb) \(count) \(pattern.phrase)."
        case let .agent(itemTitle):
            why = "The agent marked “\(itemTitle)” as Ignore."
        }
        return why + " A mute rule would move \(pattern.phrase) to Muted from now on. You can turn it off "
            + "in Settings › Filters."
    }

    /// The rule accepting adds: a local mute rule, never an archive rule.
    public func makeRule(id: String = UUID().uuidString) -> InboxRule {
        InboxRule(id: id, name: pattern.title, isEnabled: true, action: .mute, conditions: pattern.conditions)
    }
}

/// One row the user archived or ignored, remembered for a while.
public struct MuteRuleSignal: Equatable, Sendable, Codable {
    public enum Action: String, Equatable, Hashable, Sendable, Codable {
        /// Archived from the toolbar, a swipe, a shortcut or a suggestion.
        case archived
        /// A confirmed action on a suggestion the agent marked Ignore.
        case ignored
    }

    public var itemID: String
    /// The issue the row is about, else the row itself: several rows about
    /// one issue count as one.
    public var subjectKey: String
    public var patterns: [MuteRulePattern]
    public var action: Action
    public var date: Date

    public init(itemID: String, subjectKey: String, patterns: [MuteRulePattern], action: Action, date: Date) {
        self.itemID = itemID
        self.subjectKey = subjectKey
        self.patterns = patterns
        self.action = action
        self.date = date
    }
}
