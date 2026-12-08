#if os(macOS)
    import SwiftUI

    public struct AgentsRootView: View {
        private let session: AuthSession
        @State private var agents: AgentSessionsCenter

        public init(session: AuthSession) {
            self.session = session
            _agents = State(initialValue: AgentSessionsCenter(session: session, loadsOverview: true))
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
                            AgentSessionsOverview(store: store)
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
            .frame(minWidth: 420, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
            .onAppear {
                agents.panelVisibilityChanged(true)
                agents.start()
            }
            .onDisappear {
                agents.panelVisibilityChanged(false)
            }
            .onOpenURL { url in
                _ = session.receiveSignInCallback(url)
            }
            .background(LinUITheme.window)
        }
    }
#endif
