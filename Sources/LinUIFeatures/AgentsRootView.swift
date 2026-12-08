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
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .signedOut:
                    SessionWelcomeView(session: session, showsAgents: true)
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
                    .onOpenURL { url in
                        _ = session.receiveSignInCallback(url)
                    }
                }
            }
            .frame(minWidth: 420, minHeight: 320)
            .background(LinUITheme.window)
        }
    }
#endif
