#if os(macOS)
    import Foundation
    import LinUIAgent
    import LinUICore
    import SwiftUI

    extension AgentRunLog {
        /// The runs of the Local agent mock: a Guide still writing, a done
        /// suggestion and a done triage pass. For previews and snapshots.
        static func sample(now: Date = Date()) -> AgentRunLog {
            let pullRequest = PullRequestKey(owner: "northwind", repo: "atlas-sync", number: 1287)
            let clock = SampleClock(now.addingTimeInterval(-60))
            let log = AgentRunLog(now: { clock.date })
            log.configure(isRecording: true, keepsDiffs: false)
            if let triage = log.begin(.triage(notifications: 8), backend: .codexACP) {
                log.record(.message("8 notifications triaged."), in: triage.id)
                clock.date += 6
                log.finish(triage.id, status: .done)
            }
            clock.date += 4
            if let suggestion = log.begin(.suggestion(pullRequest), backend: .codexACP) {
                log.record(
                    .message("Approve: the vector clock change is covered by tests."),
                    in: suggestion.id
                )
                clock.date += 11
                log.finish(suggestion.id, status: .done)
            }
            clock.date = now.addingTimeInterval(-24)
            guard let guide = log.begin(.guide(pullRequest), backend: .codexACP) else {
                return log
            }
            let events: [AgentSessionEvent] = [
                .thought("The resolver switch is the core change; the engine call sites follow it."),
                .toolCall(AgentToolCall(
                    id: "read-1",
                    title: "Read ConflictResolver.swift",
                    kind: "read",
                    status: .completed,
                    output: "64 lines · last-write-wins replaced by VectorClock.compare"
                )),
                .message("Core change is the switch on `VectorClock.compare` in ConflictResolver. "
                    + "I'll put that first, then the engine call sites, then the new clock tests.\n\n"
                    + "Equal clocks still fall into `.concurrent` and merge — I'll flag that as a watch note, "
                    + "not a blocker."),
                .plan([
                    AgentPlanEntry(content: "Outline core vs supporting files", status: .completed),
                    AgentPlanEntry(content: "Write Tests section", status: .inProgress),
                    AgentPlanEntry(content: "Fold generated lockfiles"),
                ]),
                .message("Drafting the Tests section…"),
                .usage(AgentUsage(inputTokens: 4200, outputTokens: 1100)),
            ]
            for event in events {
                log.record(event, in: guide.id)
            }
            return log
        }
    }

    /// A clock the sample moves by hand.
    private final class SampleClock: @unchecked Sendable {
        var date: Date

        init(_ date: Date) {
            self.date = date
        }
    }

    #Preview("Local agent") {
        LocalAgentSessionsView(
            runs: .sample(),
            offReason: nil,
            actions: .none
        )
        .frame(width: 440, height: 640)
    }

    #Preview("Agent off") {
        LocalAgentSessionsView(
            runs: AgentRunLog(),
            offReason: .disabled,
            actions: .none
        )
        .frame(width: 440, height: 640)
    }
#endif
