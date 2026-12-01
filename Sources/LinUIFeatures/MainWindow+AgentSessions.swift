import LinUICore
import SwiftUI

extension MainWindow {
    /// The toolbar's agent indicator, and the open issue for the panel's
    /// This issue filter.
    func agentChrome(_ content: some View) -> some View {
        content.modifier(AgentSessionsWindowChrome(issueID: selectedItem?.issueID))
    }
}

/// Reads the shared `AgentSessionsCenter` from the environment; previews and
/// windows without one show nothing.
private struct AgentSessionsWindowChrome: ViewModifier {
    var issueID: String?
    @Environment(AgentSessionsCenter.self) private var center: AgentSessionsCenter?

    func body(content: Content) -> some View {
        content
            .toolbar {
                // Only where the app can show the panel (the Mac).
                if let center, center.presenter != nil {
                    ToolbarItem(placement: .primaryAction) {
                        AgentSessionsToolbarButton(center: center)
                    }
                }
            }
            .onChange(of: issueID, initial: true) { (_: String?, issueID: String?) in
                center?.focusedIssueID = issueID
            }
    }
}
