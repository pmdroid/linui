#if os(macOS)
    import SwiftUI

    public struct AgentsRootView: View {
        private let session: AuthSession

        public init(session: AuthSession) {
            self.session = session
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
                        browseSampleWorkspace: {}
                    )
                case .signedIn, .sampleWorkspace:
                    VStack {
                        if let notice = session.accountsNotice {
                            Label(notice, systemImage: "exclamationmark.circle")
                                .foregroundStyle(.orange)
                                .padding()
                        }
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                    .toolbar {
                        ToolbarItem(placement: .automatic) {
                            WorkspaceHeader(identity: session.sidebarIdentity)
                                .environment(
                                    \.workspaceSwitcher,
                                    WorkspaceSwitcher(session: session, showsSample: false)
                                )
                        }
                    }
                    .keychainSaveBanner(session: session, github: nil)
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
            .onOpenURL { url in
                _ = session.receiveSignInCallback(url)
            }
            .background(LinUITheme.window)
        }
    }
#endif
