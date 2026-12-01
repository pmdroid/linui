import Foundation
import LinUICore
import Observation

/// Turns inbox polls into local notifications and handles their actions.
/// One per app, created before launch finishes and shared through the
/// environment.
///
/// Each poll is checked against the ledger in `UserDefaults`
/// (`NotificationPlanner`), and the ledger is saved before anything is
/// posted, so neither a later poll nor a relaunch alerts the same row twice.
/// Sign-out purges the ledger (`LocalAccountData.accountKeys`).
@MainActor
@Observable
public final class InboxNotifier {
    public private(set) var preferences: NotificationPreferences
    public private(set) var authorization: NotificationAuthorization = .unavailable
    /// Rows of the most recent poll, for the test notification.
    private var latestItems: [InboxItem] = []

    private let state: NotificationStateStore
    private let openURL: @MainActor (URL) -> Void
    @ObservationIgnored private var service: LocalNotificationService?
    /// The open window's controller, so Mark read updates the list at once.
    @ObservationIgnored private weak var controller: InboxController?
    /// Sends Mark read when no window is open.
    @ObservationIgnored private var actions: (any InboxActionPerforming)?

    /// - Parameter openURL: opens a `linui://inbox/<id>` link. The app passes
    ///   one that brings a window forward, creating one if every window is closed.
    public init(
        defaults: UserDefaults = .standard,
        openURL: @escaping @MainActor (URL) -> Void
    ) {
        let state = NotificationStateStore(defaults: defaults)
        self.state = state
        preferences = state.loadPreferences()
        self.openURL = openURL
        service = LocalNotificationService.makeIfAvailable { [weak self] action in
            self?.handle(action)
        }
    }

    public var isAvailable: Bool {
        service != nil
    }

    /// True when Settings can post a test banner.
    public var canSendTest: Bool {
        isAvailable && authorization == .allowed && !latestItems.isEmpty
    }

    /// Asks for permission on first launch, while notifications are on.
    public func start() async {
        guard let service else {
            authorization = .unavailable
            return
        }
        var status = await service.authorization()
        if status == .notDetermined, preferences.isEnabled {
            status = await service.requestAuthorization()
        }
        authorization = status
    }

    /// Called by the inbox window so Mark read goes through its controller.
    public func connect(controller: InboxController, actions: any InboxActionPerforming) {
        self.controller = controller
        self.actions = actions
    }

    /// The poll diff. Call after every successful poll with all polled rows.
    ///
    /// A poll that changed nothing is skipped. Otherwise every row is checked
    /// against the ledger, which also covers rows that arrived while the app
    /// was closed. Rows are recorded even while notifications are off or not
    /// allowed, so turning them on later does not replay the backlog.
    /// `hiddenIDs` are the rows the inbox rules hide or silence (muted and
    /// hidden projects): they never alert.
    public func didPoll(items: [InboxItem], diff: InboxDiff?, hiddenIDs: Set<String> = []) {
        latestItems = items.filter { !hiddenIDs.contains($0.id) }
        if let diff, diff.isEmpty, !diff.isInitialLoad {
            return
        }
        let plan = NotificationPlanner.plan(
            items: items,
            ledger: state.loadLedger(),
            preferences: preferences,
            hiddenIDs: hiddenIDs,
            now: Date()
        )
        state.saveLedger(plan.ledger)
        guard let service else {
            return
        }
        service.withdraw(plan.withdrawnIDs)
        var contents = plan.alerts.map(LocalNotificationContent.init(item:))
        if plan.overflowCount > 0 {
            contents.append(.summary(count: plan.overflowCount))
        }
        guard !contents.isEmpty else {
            return
        }
        Task {
            for content in contents {
                await service.post(content)
            }
        }
    }

    public func setEnabled(_ enabled: Bool) {
        preferences.isEnabled = enabled
        state.savePreferences(preferences)
        if enabled, authorization == .notDetermined {
            Task {
                await requestAuthorization()
            }
        }
    }

    public func setCategory(_ category: AlertCategory, enabled: Bool) {
        preferences.setCategory(category, enabled: enabled)
        state.savePreferences(preferences)
    }

    public func requestAuthorization() async {
        guard let service else {
            return
        }
        authorization = await service.requestAuthorization()
    }

    public func refreshAuthorization() async {
        guard let service else {
            authorization = .unavailable
            return
        }
        authorization = await service.authorization()
    }

    /// Posts the newest unread row, outside the ledger, so the actions can be
    /// tried without waiting for a new notification.
    public func sendTestNotification() {
        let unread = latestItems.filter(\.isUnread).max { $0.createdAt < $1.createdAt }
        guard let service, let item = unread ?? latestItems.first else {
            return
        }
        let content = LocalNotificationContent(item: item)
        Task {
            await service.post(content)
        }
    }

    func handle(_ action: LocalNotificationAction) {
        switch action {
        case let .open(itemID):
            openURL(InboxDeepLink.url(itemID: itemID))
        case let .markRead(itemID):
            markRead(itemID)
        case .dismiss:
            break
        }
    }

    private func markRead(_ itemID: String) {
        state.saveLedger(NotificationPlanner.forget(alertFor: itemID, in: state.loadLedger()))
        if let controller, controller.item(id: itemID) != nil {
            _ = controller.setRead(true, id: itemID)
        } else if let actions {
            // The row is not listed (yet), so there is nothing to roll back,
            // but a failed call still shows in the window and the menu bar.
            Task { [weak controller = self.controller] in
                do {
                    try await actions.setRead(true, notificationID: itemID)
                } catch {
                    controller?.reportFailure("mark the notification as read", error)
                }
            }
        }
    }
}
