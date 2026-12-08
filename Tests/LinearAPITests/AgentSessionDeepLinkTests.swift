import Foundation
import LinearAPI
import LinUICore
import Testing

struct AgentSessionDeepLinkTests {
    @Test(arguments: [
        AgentSessionDeepLink(
            sessionID: "262ded77-48f0-4461-84b3-2d11829b758a",
            workspaceID: "workspace+test"
        ),
        AgentSessionDeepLink(sessionID: "sample-session-paws", workspaceID: LinearAccount.sample.workspaceID),
    ])
    func roundTripsSessionAndWorkspace(link: AgentSessionDeepLink) throws {
        let url = try #require(link.url)
        #expect(url.scheme == AppIdentity.agentsBundleID)
        #expect(url.host == "session")
        #expect(AgentSessionDeepLink(url: url) == link)
    }

    @Test(arguments: [
        "com.pmdroid.linui.agents://oauth/callback",
        "com.pmdroid.linui://session/sample-session-paws?workspace=sample",
        "com.pmdroid.linui.agents://session/sample-session-paws",
        "com.pmdroid.linui.agents://session/sample-session-paws?workspace=",
        "com.pmdroid.linui.agents://session/session%2Fother?workspace=sample",
    ])
    func rejectsOtherRoutesAndMalformedLinks(rawURL: String) throws {
        let url = try #require(URL(string: rawURL))
        #expect(AgentSessionDeepLink(url: url) == nil)
    }
}
