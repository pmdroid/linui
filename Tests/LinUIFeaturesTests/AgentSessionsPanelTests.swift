import AppKit
import Foundation
@testable import LinUIAgent
@testable import LinUICore
@testable import LinUIFeatures
import SwiftUI
import Testing

/// The Agent sessions panel's Local agent tab (PAS-3089), rendered like the
/// mock: a running Guide with a thought, a tool call, Markdown, a plan and
/// token use, under a done suggestion and triage pass. The PNGs go with the
/// other snapshots (`LINUI_SNAPSHOT_DIR`).
@MainActor
struct AgentSessionsPanelTests {
    private static let size = CGSize(width: 440, height: 680)

    private func panel(runs: AgentRunLog, offReason: GuideAgentOffReason? = nil) -> some View {
        LocalAgentSessionsView(runs: runs, offReason: offReason, actions: .none)
            .background(LinUITheme.list)
            .frame(width: Self.size.width, height: Self.size.height)
    }

    @Test(arguments: [ThemeAppearance.light, .dark])
    func localAgentTabMatchesTheMock(appearance: ThemeAppearance) throws {
        let runs = AgentRunLog.sample()
        #expect(runs.runs.map(\.title) == [
            "Guide · atlas-sync#1287",
            "Suggestion · atlas-sync#1287",
            "Triage · 8 notifications",
        ])
        #expect(runs.selectedRun?.status == .running)

        let image = try Snapshot.render(
            panel(runs: runs),
            appearance: appearance,
            name: "agent-sessions-local-\(appearance)"
        )
        #expect(image.rep.pixelsWide > 0)
        let luminance = image.medianLuminance()
        if appearance == .dark {
            #expect(luminance < 0.5, "median luminance \(luminance)")
        } else {
            #expect(luminance > 0.5, "median luminance \(luminance)")
        }
    }

    @Test func theTabExplainsThatNothingIsRecordedWhileTheAgentIsOff() throws {
        let runs = AgentRunLog()
        #expect(!runs.isRecording)
        let image = try Snapshot.render(
            panel(runs: runs, offReason: .disabled),
            appearance: .light,
            name: "agent-sessions-local-off"
        )
        #expect(image.rep.pixelsWide > 0)
    }
}
