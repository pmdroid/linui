import Foundation
@testable import LinearAPI
import LinUICore
import Testing
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Read, unread, archive and snooze reach a running pmdroid/finear and survive
/// the polls after them (PAS-3072), through the real client and the shared
/// controller.
///
/// Each action races a poll that was already in flight: finear answers it
/// before the mutation, and the answer is delivered after Linear confirmed
/// the mutation. That stale poll must not revert the row. The next poll then
/// has to show the change on the server, and the controller must agree.
///
/// Off unless `LINUI_FINEAR_URL` names finear's GraphQL endpoint, for example
/// `http://127.0.0.1:4471/graphql`. Use a freshly seeded server: the test
/// changes the primary workspace's inbox. It needs finear's
/// `inboxNotificationUpdate` and `notificationArchiveAll`, which Linear's
/// schema has, and the seeded ENG-1 stack of two notifications.
@MainActor
@Suite(.enabled(if: finearEndpoint != nil), .serialized)
struct FinearInboxSyncTests {
    private let endpoint: URL
    private let transport = APIKeyTransport(key: "finear-fixture-primary-key")
    private let controller: InboxController
    private let client: LinearInboxClient

    init() async throws {
        endpoint = try #require(finearEndpoint)
        client = LinearInboxClient(transport: transport, endpoint: endpoint)
        controller = try await InboxController(
            items: client.fetchInbox().items,
            actions: LinearInboxActions(transport: transport, endpoint: endpoint)
        )
    }

    @Test func readUnreadArchiveAndSnoozeSurviveAnInFlightPoll() async throws {
        // Auto-mark-read on open, the way the list's selection callback runs it.
        let opened = try #require(controller.visibleItems.first { $0.isUnread }?.id)
        try await race { await controller.didOpen(id: opened, autoMarkRead: true)?.value }
        try await expectOnServer { $0.first { $0.id == opened }?.isUnread == false }
        #expect(controller.item(id: opened)?.isUnread == false)

        // Manual unread, then read again.
        try await race { await controller.setRead(false, id: opened)?.value }
        try await expectOnServer { $0.first { $0.id == opened }?.isUnread == true }
        #expect(controller.item(id: opened)?.isUnread == true)
        try await race { await controller.toggleRead(id: opened)?.value }
        try await expectOnServer { $0.first { $0.id == opened }?.isUnread == false }
        #expect(controller.item(id: opened)?.isUnread == false)

        // Archive a stack of two notifications: the whole stack leaves, rather
        // than coming back under its other notification's id.
        let stack = try #require(controller.items.first { $0.issueIdentifier == "ENG-1" })
        try await race { await controller.archive(id: stack.id)?.value }
        try await expectOnServer { rows in !rows.contains { $0.issueID == stack.issueID } }
        #expect(!controller.items.contains { $0.issueID == stack.issueID })

        // Snooze.
        let snoozed = try #require(controller.visibleItems.first?.id)
        try await race {
            await controller.snooze(id: snoozed, until: Date().addingTimeInterval(3600))?.value
        }
        try await expectOnServer { rows in !rows.contains { $0.id == snoozed } }
        #expect(controller.item(id: snoozed) == nil)
    }

    /// Sends a poll, lets finear answer it, runs `mutation` to the end, and
    /// only then hands the poll's (stale) rows to the controller.
    private func race(_ mutation: () async -> Void) async throws {
        let before = controller.items
        let gate = ResponseGate()
        let poll = Task {
            try await LinearInboxClient(
                transport: GatedTransport(base: transport, gate: gate),
                endpoint: endpoint
            )
            .fetchInbox().items
        }
        await gate.waitForResponse()
        await mutation()
        #expect(controller.failure == nil, "\(controller.failure?.message ?? "")")
        let shown = controller.items
        #expect(shown != before)
        await gate.release()
        try await controller.applyPoll(poll.value)
        #expect(controller.items == shown)
    }

    /// The next poll shows the change on finear itself, and the controller
    /// stops holding it on top.
    private func expectOnServer(_ check: ([InboxItem]) -> Bool) async throws {
        let rows = try await client.fetchInbox().items
        #expect(check(rows))
        controller.applyPoll(rows)
        #expect(controller.state.settlingChanges.isEmpty)
    }
}

/// Holds responses until `release()`.
private actor ResponseGate {
    private var released = false
    private var answered = false
    private var waitingForRelease: [CheckedContinuation<Void, Never>] = []
    private var waitingForResponse: [CheckedContinuation<Void, Never>] = []

    func didAnswer() async {
        answered = true
        waitingForResponse.forEach { $0.resume() }
        waitingForResponse = []
        if !released {
            await withCheckedContinuation { waitingForRelease.append($0) }
        }
    }

    func waitForResponse() async {
        if !answered {
            await withCheckedContinuation { waitingForResponse.append($0) }
        }
    }

    func release() {
        released = true
        waitingForRelease.forEach { $0.resume() }
        waitingForRelease = []
    }
}

/// Sends at once, then keeps the response until the gate opens.
private struct GatedTransport: HTTPTransport {
    var base: any HTTPTransport
    var gate: ResponseGate

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let response = try await base.send(request)
        await gate.didAnswer()
        return response
    }
}
