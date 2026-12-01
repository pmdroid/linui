import Foundation
@testable import LinUICore
import Testing

struct WorkspaceSwitcherStateTests {
    private func account(_ number: Int, workspace: String? = nil) -> LinearAccount {
        LinearAccount(
            userID: "user-\(number)",
            name: "Human \(number)",
            displayName: "human\(number)",
            email: "human\(number)@example.test",
            avatarURL: nil,
            workspaceID: "org-\(number)",
            workspaceName: workspace ?? "Workspace \(number)",
            workspaceURLKey: "ws\(number)"
        )
    }

    @Test func listsEveryWorkspaceAndMarksTheShownOne() {
        let state = WorkspaceSwitcherState(
            workspaces: [
                LinearWorkspaceDirectory.Entry(id: "org-1", account: account(1)),
                LinearWorkspaceDirectory.Entry(id: "org-2", account: account(2, workspace: "other")),
            ],
            selectedID: "org-2",
            isSampleSelected: false
        )

        #expect(state.workspaces.map(\.name) == ["Workspace 1", "other"])
        #expect(state.workspaces.map(\.monogram) == ["W", "O"])
        #expect(state.workspaces.map(\.userName) == ["Human 1", "Human 2"])
        #expect(state.workspaces.map(\.isSelected) == [false, true])
        #expect(!state.isSampleSelected)
    }

    @Test func aWorkspaceStillLoadingHasAPlaceholderName() {
        let state = WorkspaceSwitcherState(
            workspaces: [LinearWorkspaceDirectory.Entry(id: "linear", account: nil)],
            selectedID: "linear",
            isSampleSelected: false
        )

        #expect(state.workspaces.first?.name == WorkspaceSwitcherState.unloadedName)
        #expect(state.workspaces.first?.monogram == "")
        #expect(state.workspaces.first?.isSelected == true)
    }

    @Test func browsingTheSampleWorkspaceSelectsNoRealOne() {
        let state = WorkspaceSwitcherState(
            workspaces: [LinearWorkspaceDirectory.Entry(id: "org-1", account: account(1))],
            selectedID: nil,
            isSampleSelected: true
        )

        #expect(state.isSampleSelected)
        #expect(state.workspaces.map(\.isSelected) == [false])
    }

    @Test func theDirectoryKeepsOrderSelectionAndAccounts() throws {
        let defaults =
            try #require(UserDefaults(suiteName: "WorkspaceSwitcherStateTests-\(UUID().uuidString)"))
        let directory = LinearWorkspaceDirectory(
            entries: [
                LinearWorkspaceDirectory.Entry(id: "org-2", account: account(2)),
                LinearWorkspaceDirectory.Entry(id: "org-1", account: nil),
            ],
            selectedID: "org-1"
        )
        directory.save(to: defaults)

        #expect(LinearWorkspaceDirectory.load(from: defaults) == directory)
        #expect(LocalAccountData(directories: []).isAccountKey(LinearWorkspaceDirectory.key))
    }
}
