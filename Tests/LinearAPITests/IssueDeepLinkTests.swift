import Foundation
import LinearAPI
import Testing

struct IssueDeepLinkTests {
    @Test func roundTripsIssueAndWorkspace() throws {
        let link = IssueDeepLink(
            issueID: "262ded77-48f0-4461-84b3-2d11829b758a",
            workspaceID: "workspace+test"
        )
        let url = try #require(link.url)
        #expect(url.scheme == AppIdentity.bundleID)
        #expect(url.host == "issue")
        #expect(IssueDeepLink(url: url) == link)
    }

    @Test func acceptsIssueIdentifiers() throws {
        let url = try #require(URL(string: "com.pmdroid.linui://issue/PAS-3489"))
        #expect(IssueDeepLink(url: url) == IssueDeepLink(issueID: "PAS-3489"))
    }

    @Test(arguments: [
        "com.pmdroid.linui://oauth/callback",
        "com.pmdroid.linui.agents://issue/PAS-3489",
        "linui://inbox/PAS-3489",
        "com.pmdroid.linui://issue/",
        "com.pmdroid.linui://issue/PAS-3489/other",
        "com.pmdroid.linui://issue/PAS-3489%2Fother",
    ])
    func ignoresOtherRoutesAndMalformedIssuePaths(rawURL: String) throws {
        let url = try #require(URL(string: rawURL))
        #expect(IssueDeepLink(url: url) == nil)
    }
}
