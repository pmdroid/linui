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

    @Test(arguments: [
        CDPRouteCase(enabled: false, endpoint: true, delivery: .background, skip: "cdp-disabled"),
        CDPRouteCase(enabled: true, endpoint: false, delivery: .background, skip: "cdp-unsupported-app"),
        CDPRouteCase(enabled: true, endpoint: true, delivery: .raiseWindow, skip: "cdp-foreground-requested"),
        CDPRouteCase(enabled: true, endpoint: true, delivery: .background, skip: nil),
    ])
    func cdpEligibilityControlsAutomaticRouting(_ scenario: CDPRouteCase) {
        let tiers: [LiveInputRouter.Tier] = [
            .init(
                id: .cdp,
                canHandle: {
                    LiveCDPInput.rejection(
                        enabled: scenario.enabled, hasEndpoint: scenario.endpoint,
                        selection: .auto, delivery: scenario.delivery
                    )
                },
                post: { .ok }
            ),
            .init(id: .hid, canHandle: { nil }, post: { .ok }),
        ]
        let decision = LiveInputRouter.route(.auto, through: tiers)
        #expect(decision.tier == (scenario.skip == nil ? .cdp : .hid))
        #expect(decision.skips == (scenario.skip.map { ["cdp:\($0)"] } ?? []))
    }

    struct CDPRouteCase: Sendable {
        let enabled: Bool
        let endpoint: Bool
        let delivery: LiveInputDelivery
        let skip: String?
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
