import Foundation
import LinUICore
@preconcurrency import UserNotifications

public enum NotificationAuthorization: Equatable, Sendable {
    /// The process has no app bundle, so Notification Center cannot be used.
    case unavailable
    case notDetermined
    case denied
    case allowed
}

/// Posts and withdraws inbox banners through `UNUserNotificationCenter`, and
/// reports what the person did with them.
///
/// It keeps no mutable state of its own, so any task may call it.
public final class LocalNotificationService: NSObject, @unchecked Sendable {
    public typealias ResponseHandler = @MainActor @Sendable (LocalNotificationAction) -> Void

    private let center: UNUserNotificationCenter
    private let onResponse: ResponseHandler

    /// Returns nil outside an app bundle (for example `swift run`), where
    /// `UNUserNotificationCenter.current()` raises an exception.
    public static func makeIfAvailable(onResponse: @escaping ResponseHandler) -> LocalNotificationService? {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else {
            return nil
        }
        return LocalNotificationService(center: .current(), onResponse: onResponse)
    }

    /// Sets itself as the center's delegate. Create it before the app finishes
    /// launching so a click that launched the app is delivered.
    init(center: UNUserNotificationCenter, onResponse: @escaping ResponseHandler) {
        self.center = center
        self.onResponse = onResponse
        super.init()
        center.delegate = self
        center.setNotificationCategories([Self.inboxItemCategory])
    }

    static var inboxItemCategory: UNNotificationCategory {
        let markRead = UNNotificationAction(
            identifier: LocalNotificationAction.markReadIdentifier,
            title: "Mark read",
            options: []
        )
        let open = UNNotificationAction(
            identifier: LocalNotificationAction.openIdentifier,
            title: "Open",
            options: [.foreground]
        )
        return UNNotificationCategory(
            identifier: LocalNotificationContent.categoryIdentifier,
            actions: [markRead, open],
            intentIdentifiers: [],
            options: []
        )
    }

    public func authorization() async -> NotificationAuthorization {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            return .notDetermined
        case .denied:
            return .denied
        default:
            return .allowed
        }
    }

    public func requestAuthorization() async -> NotificationAuthorization {
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        return await authorization()
    }

    public func post(_ content: LocalNotificationContent) async {
        let payload = UNMutableNotificationContent()
        payload.title = content.title
        payload.subtitle = content.subtitle
        payload.body = content.body
        payload.threadIdentifier = content.threadIdentifier
        payload.sound = .default
        if let itemID = content.itemID {
            payload.categoryIdentifier = LocalNotificationContent.categoryIdentifier
            payload.userInfo = [LocalNotificationContent.itemIDKey: itemID]
        }
        let request = UNNotificationRequest(identifier: content.identifier, content: payload, trigger: nil)
        try? await center.add(request)
    }

    public func withdraw(_ identifiers: [String]) {
        guard !identifiers.isEmpty else {
            return
        }
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }
}

extension LocalNotificationService: UNUserNotificationCenterDelegate {
    public func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent _: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    public func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        let itemID = userInfo[LocalNotificationContent.itemIDKey] as? String
        let action = LocalNotificationAction(actionIdentifier: response.actionIdentifier, itemID: itemID)
        await onResponse(action)
    }
}
