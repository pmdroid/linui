import Foundation

/// How long the sidebar's Mute lasts for a project (PAS-3086).
public enum ProjectMuteDuration: String, CaseIterable, Identifiable, Sendable {
    case oneHour
    case untilTomorrow
    case forever

    public var id: String {
        rawValue
    }

    public var title: String {
        switch self {
        case .oneHour:
            "For 1 Hour"
        case .untilTomorrow:
            "Until Tomorrow"
        case .forever:
            "Forever"
        }
    }

    /// When the mute ends, like the snooze presets of the same name: an hour
    /// from `now`, or 9:00 the next day. Forever has no end.
    public func expiry(from now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .oneHour:
            SnoozePreset.oneHour.date(from: now, calendar: calendar)
        case .untilTomorrow:
            SnoozePreset.tomorrow.date(from: now, calendar: calendar)
        case .forever:
            nil
        }
    }
}

public extension InboxRule {
    /// The projects a rule names when a project is its only condition, as
    /// for rules the sidebar's Mute and Hide make. Nil for any other rule,
    /// so a rule that also pins a kind or a person mutes only part of a
    /// project and doesn't count as muting or hiding it.
    var projectOnlyReferences: [InboxRuleReference]? {
        let projects = conditions.projects
        guard !projects.isEmpty, conditions == InboxRuleConditions(projects: projects) else {
            return nil
        }
        return projects
    }

    /// The id of the rule the sidebar keeps for muting (`.silence`) or
    /// hiding (`.mute`) one project.
    static func projectRuleID(action: InboxRuleAction, projectID: String) -> String {
        "project.\(action.rawValue).\(projectID)"
    }
}

/// Which projects the rules mute or hide, for the sidebar. A project is
/// muted while an active `.silence` rule names only projects, it among
/// them, and hidden while such a "Hide from inbox" (`.mute`) rule does. So
/// a rule made in Settings › Filters counts the same as the sidebar's.
public struct ProjectRuleState: Equatable, Sendable {
    /// Muted project id → when the last of its mutes ends. Nil: never.
    public private(set) var mutedUntil: [String: Date?]
    /// Hidden projects, in the order of their rules.
    public private(set) var hidden: [InboxRuleReference]

    public static let empty = ProjectRuleState(rules: [], now: Date())

    public init(rules: [InboxRule], now: Date) {
        var mutedUntil: [String: Date?] = [:]
        var hidden: [InboxRuleReference] = []
        for rule in rules where rule.isActive(at: now) {
            guard let projects = rule.projectOnlyReferences else {
                continue
            }
            switch rule.action {
            case .silence:
                for project in projects {
                    mutedUntil[project.id] = Self.later(mutedUntil[project.id], rule.expiresAt)
                }
            case .mute:
                for project in projects where !hidden.contains(where: { $0.id == project.id }) {
                    hidden.append(project)
                }
            case .archive:
                continue
            }
        }
        self.mutedUntil = mutedUntil
        self.hidden = hidden
    }

    public func isMuted(_ projectID: String) -> Bool {
        mutedUntil[projectID] != nil
    }

    /// When a muted project's mute ends. Nil for a project muted forever,
    /// and for one that isn't muted.
    public func muteEnd(_ projectID: String) -> Date? {
        mutedUntil[projectID] ?? nil
    }

    public func isHidden(_ projectID: String) -> Bool {
        hidden.contains { $0.id == projectID }
    }

    public var hiddenIDs: Set<String> {
        Set(hidden.map(\.id))
    }

    /// Nil (forever) wins; otherwise the later date. `current` is nil when
    /// nothing was recorded yet.
    private static func later(_ current: Date??, _ next: Date?) -> Date? {
        guard let current else {
            return next
        }
        guard let existing = current, let next else {
            return nil
        }
        return max(existing, next)
    }
}

/// The sidebar's Mute, Unmute, Hide and Unhide. Each is an ordinary rule
/// change, so Settings › Filters shows the result, and editing, turning off
/// or deleting the rule there undoes it just like the menu.
public extension InboxRules {
    var projectState: ProjectRuleState {
        ProjectRuleState(rules: rules, now: now())
    }

    /// Mutes a project's rows: listed in All and in the project, but out of
    /// unread counts, the menu bar, alerts and triage, until `duration` ends.
    /// A new mute replaces the project's earlier one.
    func muteProject(
        _ project: InboxRuleReference,
        for duration: ProjectMuteDuration,
        calendar: Calendar = .current
    ) {
        let id = InboxRule.projectRuleID(action: .silence, projectID: project.id)
        removeProject(project.id, fromRulesWith: .silence, except: id)
        let rule = InboxRule(
            id: id,
            name: "Muted project: \(project.name)",
            action: .silence,
            conditions: InboxRuleConditions(projects: [project]),
            expiresAt: duration.expiry(from: now(), calendar: calendar)
        )
        addOrReplace(rule)
    }

    func unmuteProject(id projectID: String) {
        removeProject(projectID, fromRulesWith: .silence)
    }

    /// Hides a project: its rows leave All and the project for Muted, and
    /// the project moves to the sidebar's Hidden section.
    func hideProject(_ project: InboxRuleReference) {
        guard !projectState.isHidden(project.id) else {
            return
        }
        let id = InboxRule.projectRuleID(action: .mute, projectID: project.id)
        let rule = InboxRule(
            id: id,
            name: "Hidden project: \(project.name)",
            action: .mute,
            conditions: InboxRuleConditions(projects: [project])
        )
        addOrReplace(rule)
    }

    /// Adds the rule, or replaces the one with its id in place.
    private func addOrReplace(_ rule: InboxRule) {
        if self.rule(id: rule.id) == nil {
            add(rule)
        } else {
            update(rule)
        }
    }

    func unhideProject(id projectID: String) {
        removeProject(projectID, fromRulesWith: .mute)
    }

    /// Takes the project out of every project-only rule with `action`, on
    /// or off. A rule left with no project is deleted.
    private func removeProject(
        _ projectID: String,
        fromRulesWith action: InboxRuleAction,
        except keptID: String? = nil
    ) {
        for rule in rules where rule.action == action && rule.id != keptID {
            guard let projects = rule.projectOnlyReferences,
                  projects.contains(where: { $0.id == projectID })
            else {
                continue
            }
            let remaining = projects.filter { $0.id != projectID }
            if remaining.isEmpty {
                delete(id: rule.id)
            } else {
                var edited = rule
                edited.conditions.projects = remaining
                update(edited)
            }
        }
    }
}
