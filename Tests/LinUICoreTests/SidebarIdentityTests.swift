import Foundation
@testable import LinUICore
import Testing

/// PAS-3057: the sidebar named Northwind after a real sign-in.
struct SidebarIdentityTests {
    private let account = LinearAccount(
        userID: "user-1",
        name: "Ada Lovelace",
        displayName: "ada",
        email: "ada@example.com",
        avatarURL: URL(string: "https://example.com/ada.png"),
        workspaceID: "org-1",
        workspaceName: "Analytical Engines",
        workspaceURLKey: "engines"
    )

    @Test func signedInShowsTheAccountsWorkspaceAndPerson() {
        let identity = SidebarIdentity(isSampleWorkspace: false, account: account)

        #expect(identity.workspaceName == "Analytical Engines")
        #expect(identity.monogram == "A")
        #expect(identity.viewer == account.person)
        #expect(identity.viewer?.avatarURL == URL(string: "https://example.com/ada.png"))
        #expect(!identity.isPlaceholder)
        #expect(identity.workspaceName != SampleWorkspace.name)
    }

    @Test func sampleWorkspaceShowsNorthwindAndTheSampleViewer() {
        let identity = SidebarIdentity(isSampleWorkspace: true, account: .sample)

        #expect(identity == .sample)
        #expect(identity.workspaceName == "Northwind")
        #expect(identity.monogram == "N")
        #expect(identity.viewer?.displayName == SampleWorkspace.viewerName)
        #expect(!identity.isPlaceholder)
    }

    @Test func sampleWorkspaceIgnoresAnyOtherAccount() {
        #expect(SidebarIdentity(isSampleWorkspace: true, account: account) == .sample)
        #expect(SidebarIdentity(isSampleWorkspace: true, account: nil) == .sample)
    }

    /// While the viewer loads (or after it failed) the header shows a
    /// placeholder, not the sample name.
    @Test func loadingAccountShowsAPlaceholderNotNorthwind() {
        let identity = SidebarIdentity(isSampleWorkspace: false, account: nil)

        #expect(identity == .placeholder)
        #expect(identity.isPlaceholder)
        #expect(identity.workspaceName != SampleWorkspace.name)
        #expect(identity.monogram.isEmpty)
        #expect(identity.viewer == nil)
    }

    @Test func aLeftoverSampleAccountNeverNamesARealSignIn() {
        let identity = SidebarIdentity(isSampleWorkspace: false, account: .sample)
        #expect(identity == .placeholder)
    }

    @Test func monogramUsesTheFirstLetterUppercased() {
        var lowercase = account
        lowercase.workspaceName = "  eng team "
        let identity = SidebarIdentity(account: lowercase)
        #expect(identity.workspaceName == "eng team")
        #expect(identity.monogram == "E")

        var emoji = account
        emoji.workspaceName = "🛰️ Orbit"
        #expect(SidebarIdentity(account: emoji).monogram == "🛰️")
    }

    @Test func blankWorkspaceNameFallsBackToThePlaceholderTitle() {
        var blank = account
        blank.workspaceName = "   "
        let identity = SidebarIdentity(account: blank)
        #expect(identity.workspaceName == SidebarIdentity.placeholder.workspaceName)
        #expect(identity.isPlaceholder)
        #expect(identity.viewer == blank.person)
    }

    /// Without a full name the avatar uses Linear's short handle.
    @Test func viewerFallsBackToTheDisplayName() {
        var handleOnly = account
        handleOnly.name = ""
        #expect(SidebarIdentity(account: handleOnly).viewer?.displayName == "ada")
    }
}
