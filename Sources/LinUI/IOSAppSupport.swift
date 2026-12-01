#if os(iOS)
    import BackgroundTasks
    import Foundation
    import LinUICore
    import os
    import UIKit

    /// Submits the inbox's `BGAppRefreshTask` request.
    enum AppRefreshScheduler {
        private static let log = Logger(subsystem: "com.pmdroid.linui", category: "background-refresh")

        /// Asks iOS to run the inbox refresh no earlier than `earliest`. A new
        /// request replaces the pending one with the same identifier.
        ///
        /// The simulator, Low Power Mode and a disabled Background App Refresh
        /// setting refuse the request; the inbox then updates only while the
        /// app is open.
        static func submit(earliest: Date) {
            let request = BGAppRefreshTaskRequest(identifier: BackgroundRefreshPolicy.taskIdentifier)
            request.earliestBeginDate = earliest
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                log
                    .notice(
                        "Background refresh not scheduled: \(error.localizedDescription, privacy: .public)"
                    )
            }
        }
    }

    /// Opens `linui://inbox[/<id>]` links from notification banners. iOS
    /// hands the link back to the app's scene, whose `onOpenURL` selects the
    /// row (iOS/Info.plist registers the `linui` scheme).
    @MainActor
    enum AppLinks {
        static func open(_ url: URL) {
            UIApplication.shared.open(url)
        }
    }
#endif
