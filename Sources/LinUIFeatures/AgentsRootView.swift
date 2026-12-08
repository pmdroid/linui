#if os(macOS)
    import LinearAPI
    import LinUICore
    import SwiftUI

    public struct AgentsRootView: View {
        private let session: AuthSession
        private let agents: AgentSessionsCenter
        private let titleBar: AppTitleBarSwitch
        private let openIssue: (URL, URL?) -> Void
        @State private var grouping = LinearAgentSessionGrouping.project

        public init(
            session: AuthSession,
            agents: AgentSessionsCenter,
            titleBar: AppTitleBarSwitch,
            openIssue: @escaping (URL, URL?) -> Void
        ) {
            self.session = session
            self.agents = agents
            self.titleBar = titleBar
            self.openIssue = openIssue
        }

        public var body: some View {
            Group {
                switch session.state {
                case .restoring:
                    ProgressView()
                case .signedOut:
                    WelcomeView(
                        notice: session.notice,
                        isSigningIn: session.isSigningIn,
                        canSignIn: session.canSignIn,
                        showsAgents: true,
                        signIn: { authenticate in
                            Task { await session.signIn(authenticate: authenticate) }
                        },
                        browseSampleWorkspace: { session.browseSampleWorkspace() }
                    )
                case .signedIn, .sampleWorkspace:
                    VStack {
                        if let notice = session.accountsNotice {
                            Label(notice, systemImage: "exclamationmark.circle")
                                .foregroundStyle(.orange)
                                .padding()
                        }
                        if let store = agents.linear {
                            AgentSessionsOverview(
                                store: store,
                                grouping: grouping,
                                openIssue: openSessionIssue
                            )
                            .id(ObjectIdentifier(store))
                        } else {
                            ProgressView()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(minWidth: 880, maxWidth: .infinity)
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            WorkspaceHeader(identity: session.sidebarIdentity)
                                .environment(
                                    \.workspaceSwitcher,
                                    WorkspaceSwitcher(session: session)
                                )
                        }
                    }
                    .keychainSaveBanner(session: session, github: nil)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .macWindowMinimumSize()
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    HStack(spacing: 12) {
                        titleBar
                        if agents.linear != nil {
                            groupingPicker
                        }
                    }
                }
            }
            .onAppear { agents.panelVisibilityChanged(true) }
            .onDisappear { agents.panelVisibilityChanged(false) }
            .onChange(of: agents.linear.map { ObjectIdentifier($0) }) {
                grouping = .project
            }
            .onOpenURL { url in
                _ = session.receiveSignInCallback(url)
            }
            .background(LinUITheme.window)
        }

        private func openSessionIssue(_ agentSession: LinearAgentSession) {
            guard let issue = agentSession.issue else { return }
            let workspaceID = session.state == .sampleWorkspace
                ? LinearAccount.sample.workspaceID : session.workspaces.selectedID
            if let url = IssueDeepLink(issueID: issue.id, workspaceID: workspaceID).url {
                openIssue(url, agentSession.url ?? issue.url)
            }
        }

        private var groupingPicker: some View {
            Picker("Group sessions", selection: $grouping) {
                ForEach(LinearAgentSessionGrouping.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }
#endif
