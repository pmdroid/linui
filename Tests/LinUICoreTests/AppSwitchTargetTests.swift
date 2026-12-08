import Foundation
import LinUICore
import Testing

struct AppSwitchTargetTests {
    @Test(arguments: AppSwitchTarget.allCases)
    func handoffPreservesFrameOnAnotherDisplay(target: AppSwitchTarget) throws {
        let frame = CGRect(x: -1600.5, y: 210.25, width: 1100, height: 720)
        let url = try #require(target.switchURL(frame: frame))
        #expect(url.scheme == target.bundleID)
        #expect(target.isSwitchURL(url))
        #expect(target.windowFrame(from: url) == frame)

        let other: AppSwitchTarget = target == .inbox ? .agents : .inbox
        #expect(!other.isSwitchURL(url))
        #expect(other.windowFrame(from: url) == nil)
    }

    @Test func canOpenWithoutChangingFrame() throws {
        let url = try #require(AppSwitchTarget.agents.switchURL(frame: nil))
        #expect(AppSwitchTarget.agents.isSwitchURL(url))
        #expect(AppSwitchTarget.agents.windowFrame(from: url) == nil)
    }

    @Test(arguments: ["0,1,2", "0,1,2,3,4", "0,1,,2,3", "0,0,nan,50", "0,inf,50,50", "0,0,50,0"])
    func invalidFrameIsIgnored(payload: String) throws {
        let url = try #require(URL(string: "com.pmdroid.linui://switch-window?frame=\(payload)"))
        #expect(AppSwitchTarget.inbox.isSwitchURL(url))
        #expect(AppSwitchTarget.inbox.windowFrame(from: url) == nil)
    }

    @Test func ignoresOAuthCallback() throws {
        let url = try #require(URL(string: "com.pmdroid.linui.agents://oauth/callback"))
        #expect(!AppSwitchTarget.agents.isSwitchURL(url))
    }
}
