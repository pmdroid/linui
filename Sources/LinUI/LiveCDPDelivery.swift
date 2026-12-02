#if os(macOS)
    import Foundation
    import LinUICore

    @MainActor
    final class LiveCDPDelivery {
        private final class Queue {
            var tail: Task<Void, Never>?
            var pending = 0
            var ended = false
            var pressedPage: String?
            var pressedButton: LiveMouseButton?
        }

        private var queues: [UInt32: Queue] = [:]

        func enqueue(
            _ event: LiveInputEvent,
            to target: LiveInputTarget,
            context: LiveInputTrace.Context,
            endpoint: LiveCDPPointer.Endpoint,
            diagnosticState: @escaping () -> String
        ) {
            let queue = queues[target.windowID] ?? Queue()
            queues[target.windowID] = queue
            if queue.pending >= 8, canDropWhenBusy(event.kind) {
                let state = diagnosticState()
                Self.record(
                    event,
                    context: context,
                    result: .skipped("cdp-queue-busy"),
                    before: state,
                    after: state
                )
                return
            }
            append(to: queue) {
                let before = diagnosticState()
                let result = await Self.deliver(event, to: target, endpoint: endpoint, queue: queue)
                Self.record(event, context: context, result: result, before: before, after: diagnosticState())
            }
        }

        private func canDropWhenBusy(_ kind: LiveInputEvent.Kind) -> Bool {
            switch kind {
            case .mouseMoved, .mouseDragged, .scroll: true
            default: false
            }
        }

        func enqueueKey(for windowID: UInt32, post: @escaping () -> Void) -> Bool {
            guard let queue = queues[windowID], queue.pending > 0 else { return false }
            append(to: queue) {
                if !queue.ended {
                    post()
                }
            }
            return true
        }

        func end(windowID: UInt32) {
            queues.removeValue(forKey: windowID)?.ended = true
        }

        private func append(to queue: Queue, run: @escaping @MainActor () async -> Void) {
            let previous = queue.tail
            queue.pending += 1
            queue.tail = Task {
                await previous?.value
                await run()
                queue.pending -= 1
                if queue.pending == 0 {
                    queue.tail = nil
                }
            }
        }

        private static func deliver(
            _ event: LiveInputEvent,
            to target: LiveInputTarget,
            endpoint: LiveCDPPointer.Endpoint,
            queue: Queue
        ) async -> LiveInputResult {
            guard !queue.ended, UserDefaults.standard.bool(forKey: LiveCDPInput.enabledKey) else {
                return .skipped("cdp-interaction-ended")
            }
            switch event.kind {
            case .mouseDown where queue.pressedButton != nil:
                return .skipped("cdp-button-already-pressed")
            case let .mouseUp(button), let .mouseDragged(button):
                guard queue.pressedButton == button else { return .skipped("cdp-no-matching-press") }
            default:
                break
            }
            defer {
                if case .mouseUp = event.kind {
                    queue.pressedPage = nil
                    queue.pressedButton = nil
                }
            }
            do {
                let page = try await LiveCDPPointer.dispatch(
                    event, to: target, endpoint: endpoint, pinnedPage: queue.pressedPage,
                    stillInteracting: {
                        !queue.ended && UserDefaults.standard.bool(forKey: LiveCDPInput.enabledKey)
                    }
                )
                if case let .mouseDown(button) = event.kind {
                    queue.pressedPage = page
                    queue.pressedButton = button
                }
                return .ok
            } catch let error as LiveCDPConnection.Failure {
                return error == .rejected ? .failed(error.rawValue) : .skipped(error.rawValue)
            } catch {
                return .failed("cdp-connection")
            }
        }

        private static func record(
            _ event: LiveInputEvent, context: LiveInputTrace.Context,
            result: LiveInputResult, before: String, after: String
        ) {
            LiveInputTrace.shared.record(
                event, context: context, tier: .cdp,
                result: result, before: before, after: after
            )
        }
    }
#endif
