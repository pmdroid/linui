import LinUICore
import SwiftUI

/// Settings › Notifications: the main switch, one toggle per category, and
/// the macOS permission state.
public struct NotificationSettingsView: View {
    private let notifier: InboxNotifier
    @Environment(\.openURL) private var openURL

    private static let systemSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
    )

    public init(notifier: InboxNotifier) {
        self.notifier = notifier
    }

    public var body: some View {
        Form {
            Section {
                Toggle("Notify me about new inbox items", isOn: enabledBinding)
                permissionRow
            }
            Section("Categories") {
                ForEach(AlertCategory.allCases) { category in
                    Toggle(isOn: binding(for: category)) {
                        Text(category.title)
                        Text(category.detail)
                    }
                }
            }
            .disabled(!notifier.preferences.isEnabled)
            Section {
                Button("Send Test Notification") {
                    notifier.sendTestNotification()
                }
                .disabled(!notifier.canSendTest)
            } footer: {
                Text("Posts your newest unread notification so you can try Open and Mark read.")
            }
        }
        .formStyle(.grouped)
        .task {
            await notifier.refreshAuthorization()
        }
    }

    @ViewBuilder
    private var permissionRow: some View {
        switch notifier.authorization {
        case .allowed:
            LabeledContent("macOS permission", value: "Allowed")
        case .notDetermined:
            LabeledContent("macOS permission") {
                Button("Allow Notifications…") {
                    Task {
                        await notifier.requestAuthorization()
                    }
                }
            }
        case .denied:
            LabeledContent("macOS permission") {
                Button("Open System Settings") {
                    if let url = Self.systemSettingsURL {
                        openURL(url)
                    }
                }
            }
            Text("Notifications for LinUI are off in System Settings › Notifications.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .unavailable:
            Text("Notifications need the app bundle. Run `mise run build` and open build/LinUI.app.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { notifier.preferences.isEnabled },
            set: { notifier.setEnabled($0) }
        )
    }

    private func binding(for category: AlertCategory) -> Binding<Bool> {
        Binding(
            get: { notifier.preferences.isCategoryEnabled(category) },
            set: { notifier.setCategory(category, enabled: $0) }
        )
    }
}
