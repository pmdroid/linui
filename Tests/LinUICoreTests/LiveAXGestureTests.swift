import Foundation
import LinUICore
import Testing

@MainActor
struct LiveAXGestureTests {
    @Test
    func primaryClickPressesOnlyOnReleaseOverTheSameElement() {
        let input = Input()
        let down = input.send(.mouseDown(.left))
        #expect(down.tier == .ax)
        #expect(down.result == .skipped("ax-awaiting-release"))
        #expect(input.pressed.isEmpty)

        let up = input.send(.mouseUp(.left))
        #expect(up.tier == .ax)
        #expect(up.result == .ok)
        #expect(input.pressed == [1])
        #expect(input.pointerEvents.isEmpty)
    }

    @Test
    func dragReplaysTheDownAndKeepsThePointerTierUntilRelease() {
        let input = Input()
        _ = input.send(.mouseDown(.left))
        _ = input.send(.mouseDragged(.left))
        _ = input.send(.mouseUp(.left), selection: .ax)

        #expect(input.pointerEvents == [.mouseDown(.left), .mouseDragged(.left), .mouseUp(.left)])
        #expect(input.pointerSelections == [.auto, .hid, .hid])
        #expect(input.matchCount == 1)
        #expect(input.pressed.isEmpty)
    }

    @Test
    func pointerDownKeepsOwnershipWhenReleaseWouldMatchAX() {
        let input = Input()
        let down = input.send(.mouseDown(.left), match: .skipped("ax-window-ambiguous"))
        let up = input.send(.mouseUp(.left))

        #expect(down.skips == ["ax:ax-window-ambiguous"])
        #expect(up.tier == .hid)
        #expect(input.pointerEvents == [.mouseDown(.left), .mouseUp(.left)])
        #expect(input.matchCount == 1)
        #expect(input.pressed.isEmpty)
    }

    @Test
    func queuedHIDDownKeepsOwnershipUntilRelease() {
        let input = Input()
        input.hidResult = .queued
        let down = input.send(.mouseDown(.left), match: .skipped("ax-no-pressable-element"))
        input.hidResult = .ok
        let up = input.send(.mouseUp(.left), selection: .skylight)

        #expect(down.result == .queued)
        #expect(up.tier == .hid)
        #expect(input.pointerSelections == [.auto, .hid])
    }

    @Test
    func cdpPressKeepsDragAndReleaseEvenWhenAXIsSelectedNext() {
        let input = Input()
        let down = input.send(.mouseDown(.left), selection: .cdp)
        let drag = input.send(.mouseDragged(.left), selection: .ax)
        let up = input.send(.mouseUp(.left), selection: .ax)

        #expect(down.tier == .cdp)
        #expect(drag.tier == .cdp)
        #expect(up.tier == .cdp)
        #expect(input.pointerSelections == [.cdp, .cdp, .cdp])
        #expect(input.matchCount == 0)
    }

    @Test
    func changedElementReplaysTheOriginalDownAndUp() {
        let input = Input()
        _ = input.send(.mouseDown(.left))
        let up = input.send(.mouseUp(.left), match: .element(2))

        #expect(up.skips == ["ax:ax-release-element-changed"])
        #expect(input.pointerEvents == [.mouseDown(.left), .mouseUp(.left)])
        #expect(input.pressed.isEmpty)
    }

    @Test
    func forcedAXRejectsDragsWithoutPostingPointerEvents() {
        let input = Input()
        _ = input.send(.mouseDown(.left), selection: .ax)
        let drag = input.send(.mouseDragged(.left), selection: .ax)
        _ = input.send(.mouseUp(.left), selection: .ax)

        #expect(drag.skips == ["ax:ax-drag"])
        #expect(input.pointerEvents.isEmpty)
        #expect(input.pressed.isEmpty)
    }

    @Test
    func failedAXPressDoesNotReplayTheClick() {
        let input = Input()
        input.pressResult = .failed("ax-press-error")
        _ = input.send(.mouseDown(.left))
        let up = input.send(.mouseUp(.left))

        #expect(up.result == .failed("ax-press-error"))
        #expect(input.pointerEvents.isEmpty)
    }

    @Test
    func secondaryAndClampedEventsDoNotProbeAX() {
        let input = Input()
        let secondary = input.send(.mouseDown(.right))
        _ = input.send(.mouseDown(.left))
        let release = input.send(.mouseUp(.left), clamped: true)

        #expect(secondary.skips == ["ax:ax-primary-click-only"])
        #expect(release.skips == ["ax:ax-point-outside-window"])
        #expect(input.matchCount == 1)
        #expect(input.pressed.isEmpty)
    }

    @MainActor
    private final class Input {
        var gesture = LiveAXGesture<Int>(sameElement: ==)
        var pointerEvents: [LiveInputEvent.Kind] = []
        var pointerSelections: [LiveInputTier] = []
        var pressed: [Int] = []
        var matchCount = 0
        var pressResult = LiveInputResult.ok
        var hidResult = LiveInputResult.ok

        func send(
            _ kind: LiveInputEvent.Kind,
            selection: LiveInputTier = .auto,
            match: LiveAXGesture<Int>.Match = .element(1),
            clamped: Bool = false
        ) -> LiveInputRouter.Decision {
            var event = LiveInputEvent(kind: kind, windowPoint: CGPoint(x: 10, y: 10), clickCount: 1)
            event.isClamped = clamped
            return gesture.route(event, selection: selection, match: {
                self.matchCount += 1
                return match
            }, press: {
                self.pressed.append($0)
                return self.pressResult
            }, pointer: { input, route in
                self.pointerEvents.append(input.kind)
                self.pointerSelections.append(route)
                return LiveInputRouter.route(route, through: [
                    .init(id: .hid, canHandle: { nil }, post: { self.hidResult }),
                    .init(id: .cdp, canHandle: { nil }, post: { .ok }),
                ])
            })
        }
    }
}
