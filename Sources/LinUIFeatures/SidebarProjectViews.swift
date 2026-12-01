import LinUICore
import SwiftUI

/// What the sidebar needs to mute, hide and restore projects (PAS-3086):
/// which projects the rules mute or hide, and the rule changes behind the
/// context menu. Every action is a rule change, so Settings › Filters stays
/// in step.
struct SidebarProjectControls {
    var state: ProjectRuleState
    var mute: @MainActor (InboxRuleReference, ProjectMuteDuration) -> Void
    var unmute: @MainActor (String) -> Void
    var hide: @MainActor (InboxRuleReference) -> Void
    var unhide: @MainActor (String) -> Void

    @MainActor
    init(rules: InboxRules, onHide: @escaping @MainActor (String) -> Void = { _ in }) {
        state = rules.projectState
        mute = { project, duration in rules.muteProject(project, for: duration) }
        unmute = { id in rules.unmuteProject(id: id) }
        hide = { project in
            rules.hideProject(project)
            onHide(project.id)
        }
        unhide = { id in rules.unhideProject(id: id) }
    }

    /// The project a sidebar bucket stands for, or nil for All, No project,
    /// Reviews, Muted and Other.
    static func reference(for bucket: InboxBucket) -> InboxRuleReference? {
        guard case let .project(id) = bucket.id else {
            return nil
        }
        return InboxRuleReference(id: id, name: bucket.name)
    }

    /// "Muted until 14:00", "Muted until tomorrow, 09:00", or "Muted".
    func muteHelp(_ projectID: String) -> String {
        guard let end = state.muteEnd(projectID) else {
            return "Muted. Its notifications don't count as unread or alert."
        }
        let time = end.formatted(
            date: Calendar.current.isDateInToday(end) ? .omitted : .abbreviated,
            time: .shortened
        )
        return "Muted until \(time). Its notifications don't count as unread or alert."
    }
}

/// The context menu of a project row: Mute (1 hour, until tomorrow,
/// forever) or Unmute, and Hide.
struct SidebarProjectMenu: View {
    let project: InboxRuleReference
    let controls: SidebarProjectControls

    var body: some View {
        if controls.state.isMuted(project.id) {
            Button("Unmute") {
                controls.unmute(project.id)
            }
        } else {
            Menu("Mute") {
                ForEach(ProjectMuteDuration.allCases) { (duration: ProjectMuteDuration) in
                    Button(duration.title) {
                        controls.mute(project, duration)
                    }
                }
            }
        }
        Button("Hide") {
            controls.hide(project)
        }
    }
}

/// The collapsed Hidden section at the bottom of the sidebar: hidden
/// projects, each with Unhide. Hidden projects can't be selected; Muted
/// lists their notifications.
struct SidebarHiddenSection: View {
    let controls: SidebarProjectControls
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            ForEach(controls.state.hidden) { (project: InboxRuleReference) in
                row(project)
            }
        } label: {
            Text("HIDDEN")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityLabel("Hidden projects, \(controls.state.hidden.count)")
        }
        .selectionDisabled()
    }

    private func row(_ project: InboxRuleReference) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "eye.slash")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 14)
            Text(project.name)
                .lineLimit(1)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button("Unhide") {
                controls.unhide(project.id)
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .accessibilityLabel("Unhide \(project.name)")
        }
        .selectionDisabled()
        .contextMenu {
            Button("Unhide") {
                controls.unhide(project.id)
            }
            if controls.state.isMuted(project.id) {
                Button("Unmute") {
                    controls.unmute(project.id)
                }
            }
        }
        .help("Hidden: its notifications are in Muted, not in All.")
    }
}
