import LinUICore
import Testing

@MainActor
struct LiveInputRouterTests {
    @Test
    func autoRecordsIneligibleTiersAndStopsAtFirstPost() {
        let tiers: [LiveInputRouter.Tier] = [
            .init(id: .cdp, canHandle: { "no-cdp-endpoint" }, post: unexpectedPost),
            .init(id: .ax, canHandle: { "ax-no-pressable-element" }, post: unexpectedPost),
            .init(id: .skylight, canHandle: { nil }, post: { .ok }),
            .init(id: .hid, canHandle: { nil }, post: unexpectedPost),
        ]

        let decision = LiveInputRouter.route(.auto, through: tiers)
        #expect(decision.tier == .skylight)
        #expect(decision.result == .ok)
        #expect(decision.skips == ["cdp:no-cdp-endpoint", "ax:ax-no-pressable-element"])
    }

    @Test
    func failureToPostDoesNotFallThrough() {
        let tiers: [LiveInputRouter.Tier] = [
            .init(id: .pid, canHandle: { nil }, post: { .failed("event-creation") }),
            .init(id: .hid, canHandle: { nil }, post: unexpectedPost),
        ]

        let decision = LiveInputRouter.route(.auto, through: tiers)
        #expect(decision.tier == .pid)
        #expect(decision.result == .failed("event-creation"))
    }

    @Test
    func forcedTierRunsInIsolation() {
        let tiers: [LiveInputRouter.Tier] = [
            .init(id: .ax, canHandle: { nil }, post: unexpectedPost),
            .init(id: .skylight, canHandle: { "private-api-unavailable" }, post: unexpectedPost),
            .init(id: .hid, canHandle: { nil }, post: { .ok }),
        ]

        let unavailable = LiveInputRouter.route(.pid, through: tiers)
        #expect(unavailable.tier == .pid)
        #expect(unavailable.result == .skipped("tier-unavailable"))
        let ineligible = LiveInputRouter.route(.skylight, through: tiers)
        #expect(ineligible.result == .skipped("no-eligible-tier"))
        #expect(ineligible.skips == ["skylight:private-api-unavailable"])
        #expect(LiveInputRouter.route(.hid, through: tiers).result == .ok)
    }

    @Test
    func traceExportsTheLatestTwoHundredEvents() {
        let trace = LiveInputTrace()
        for index in 0 ... 200 {
            trace.record(
                LiveInputEvent(kind: .mouseMoved),
                context: .init(tileID: "tile-\(index)", app: "Chrome", windowID: 2),
                tier: .hid,
                result: .skipped("target-not-on-screen")
            )
        }

        #expect(trace.entries.count == 200)
        #expect(trace.entries.first?.tileID == "tile-1")
        #expect(trace.entries.last?.tileID == "tile-200")
        #expect(trace.export.split(separator: "\n").count == 200)
        #expect(trace.entries.last?.summary.contains("skipped:target-not-on-screen") == true)
    }

    private func unexpectedPost() -> LiveInputResult {
        Issue.record("Unexpected tier posted")
        return .ok
    }
}
