#if os(macOS)
    import Foundation
    import Observation
    import ServiceManagement

    /// Opens LinUI at login with `SMAppService.mainApp`. macOS keeps the
    /// setting, not LinUI: the user can also change it in System Settings →
    /// General → Login Items, so `refresh()` reads it again.
    @MainActor
    @Observable
    public final class LaunchAtLogin {
        public enum Status: Equatable, Sendable {
            case enabled
            case disabled
            /// Registered, but the user has to allow it in System Settings.
            case requiresApproval
        }

        public private(set) var status: Status
        /// Why the last change failed, for example when LinUI runs outside
        /// an app bundle.
        public private(set) var error: String?

        public init() {
            status = Self.currentStatus()
        }

        /// What the toggle shows. A registration that waits for approval
        /// counts as on.
        public var isEnabled: Bool {
            status != .disabled
        }

        public func setEnabled(_ enabled: Bool) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                error = nil
            } catch {
                let action = enabled ? "turn on" : "turn off"
                self.error = "Couldn't \(action) Open at Login. \(error.localizedDescription)"
            }
            refresh()
        }

        public func refresh() {
            status = Self.currentStatus()
        }

        public func openLoginItemsSettings() {
            SMAppService.openSystemSettingsLoginItems()
        }

        private static func currentStatus() -> Status {
            switch SMAppService.mainApp.status {
            case .enabled:
                .enabled
            case .requiresApproval:
                .requiresApproval
            case .notRegistered, .notFound:
                .disabled
            @unknown default:
                .disabled
            }
        }
    }
#endif
