import AuthenticationServices
import LinearAPI
import LinUICore
import SwiftUI

/// What the sidebar header's workspace menu lists and does. `RootView`
/// provides it from the `AuthSession`; without one (previews) the header
/// only names the workspace.
struct WorkspaceSwitcher: Sendable {
    var state: WorkspaceSwitcherState
    var canAddWorkspace: Bool
    var isAddingWorkspace: Bool
    var select: @MainActor @Sendable (String) -> Void
    var browseSampleWorkspace: (@MainActor @Sendable () -> Void)?
    /// Starts a Linear sign-in that opens Linear through the closure it is
    /// given. Linear's authorize page chooses the workspace.
    var addWorkspace: @MainActor @Sendable (@escaping LinearSignInFlow.Authenticate) -> Void

    @MainActor
    init(session: AuthSession, showsSample: Bool = true) {
        state = session.switcher
        canAddWorkspace = session.canSignIn
        isAddingWorkspace = session.isSigningIn
        select = { session.select(workspaceID: $0) }
        if showsSample {
            browseSampleWorkspace = { session.browseSampleWorkspace() }
        }
        addWorkspace = { authenticate in
            Task { await session.signIn(authenticate: authenticate) }
        }
    }
}

extension EnvironmentValues {
    @Entry var workspaceSwitcher: WorkspaceSwitcher?
}

/// The top of the sidebar: the shown workspace's monogram and name. It opens
/// a menu of every signed-in workspace, the sample workspace, and Add
/// Workspace. Choosing one switches the whole window to it.
struct WorkspaceHeader: View {
    var identity: SidebarIdentity
    @Environment(\.workspaceSwitcher) private var switcher
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.openLinUISettings) private var openSettings

    /// The picker tag of the sample workspace. Workspace ids are UUIDs.
    private static let sampleTag = "linui.sample-workspace"

    var body: some View {
        if let switcher {
            Menu {
                menuItems(switcher)
            } label: {
                label(showsChevron: true)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help("Switch workspace")
            .accessibilityLabel("Workspace: \(identity.workspaceName)")
            .accessibilityHint("Shows your Linear workspaces")
        } else {
            label(showsChevron: false)
                .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func menuItems(_ switcher: WorkspaceSwitcher) -> some View {
        Picker("Workspace", selection: selection(switcher)) {
            ForEach(switcher.state.workspaces) { option in
                Text(option.name)
                    .tag(option.id)
            }
            if switcher.browseSampleWorkspace != nil {
                Text("\(SampleWorkspace.name) (sample)")
                    .tag(Self.sampleTag)
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        Divider()
        Button(switcher.isAddingWorkspace ? "Waiting for Linear…" : "Add Linear Workspace…") {
            let web = webAuthenticationSession
            switcher.addWorkspace { authorization in
                try await web.linearCallback(for: authorization)
            }
        }
        .disabled(!switcher.canAddWorkspace)
        if let openSettings {
            Button("Manage Accounts…") {
                openSettings()
            }
        }
    }

    private func selection(_ switcher: WorkspaceSwitcher) -> Binding<String> {
        Binding(
            get: {
                if switcher.state.isSampleSelected {
                    return Self.sampleTag
                }
                return switcher.state.workspaces.first { $0.isSelected }?.id ?? ""
            },
            set: { id in
                if id == Self.sampleTag {
                    switcher.browseSampleWorkspace?()
                } else {
                    switcher.select(id)
                }
            }
        )
    }

    private func label(showsChevron: Bool) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(identity.isPlaceholder ? LinUITheme.tagFill : LinUITheme.accentFill)
                .frame(width: 22, height: 22)
                .overlay {
                    // The placeholder tile is a faint fill, so its letter
                    // uses secondary text instead of white.
                    Text(identity.monogram)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(identity.isPlaceholder ? LinUITheme.secondaryText : Color.white)
                }
                .accessibilityHidden(true)
            Text(identity.workspaceName)
                .font(.headline)
                .foregroundStyle(identity.isPlaceholder ? Color.secondary : Color.primary)
                .lineLimit(1)
            if showsChevron {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}
