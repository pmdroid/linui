import Foundation
import LinearAPI
import LinUICore

/// Debug exports of inbox rows: the row menu's Export Debug Data… and Copy
/// Debug Data, and Help › Export Debug Bundle…. The app target shows the
/// save panel and writes the file (`DebugExportPanel`).
public extension AppInbox {
    // `debugCapture` (stored in AppInbox) holds inbox responses in memory
    // only while Settings › Developer is on. Every poll client gets it.

    /// True while an inbox is loaded, signed in or in the sample workspace.
    var canExportDebugData: Bool {
        sync != nil
    }

    /// Everything a debug export needs for the given rows.
    ///
    /// Raw responses come from the capture buffer (Settings › Developer).
    /// When a row isn't in it, or capture is off, the inbox is fetched again
    /// with the same query a poll sends, so no body is ever made up. The
    /// sample workspace has no Linear responses.
    ///
    /// - Parameter itemIDs: rows in export order; nil exports every row,
    ///   muted ones included.
    func debugExportInput(itemIDs: [InboxItem.ID]?) async -> InboxDebugInput? {
        guard let sync else {
            return nil
        }
        let items = debugRows(itemIDs, sync: sync)
        let captureEnabled = await debugCapture.isEnabled
        var responses = await debugCapture.responses
        var note: String?
        if let fetcher = sync.rawFetcher {
            let captured = InboxDebugExporter.nodeIDs(in: responses)
            if items.contains(where: { !captured.contains($0.id) }) {
                do {
                    responses += try await fetcher.fetchRawInbox()
                } catch {
                    note = "Re-fetching the inbox failed: \(error.localizedDescription)"
                }
            }
        } else {
            note = "The sample workspace has no Linear responses."
        }
        DebugLog.exporting(rows: items.count, captureEnabled: captureEnabled, responses: responses.count)
        return await InboxDebugInput(
            items: items,
            cachedItems: sync.workspaceCache?.storedItems(),
            responses: responses,
            rawNote: note,
            captureEnabled: captureEnabled,
            queryDocuments: [.inbox],
            logLines: DebugLog.recentLines(),
            app: DebugAppInfo.current,
            workspaceID: workspace?.id,
            generatedAt: Date(),
            options: DebugExportOptions(
                hashPersonalData: DebugPreferences.hashPersonalData(in: defaults),
                includeWorkspaceID: DebugPreferences.includeWorkspaceID(in: defaults)
            )
        )
    }

    /// Follows Settings › Developer: turning it off drops what was captured.
    internal func applyDebugCapture() {
        let capture = debugCapture
        let enabled = DebugPreferences.developerMode(in: defaults)
        Task { await capture.setEnabled(enabled) }
    }

    /// The rows as the app shows them (local read, snooze and archive
    /// changes included), falling back to the last poll's copy.
    private func debugRows(_ ids: [InboxItem.ID]?, sync: InboxSync) -> [InboxItem] {
        let polled = sync.items
        guard let ids else {
            let shown = controller?.items ?? []
            let shownIDs = Set(shown.map(\.id))
            return shown + polled.filter { !shownIDs.contains($0.id) }
        }
        return ids.compactMap { id in
            controller?.item(id: id) ?? polled.first { $0.id == id }
        }
    }
}

public extension DebugAppInfo {
    /// This build: Info.plist's version, build and `LinUIBuildSHA` (written
    /// by `Scripts/build.sh`), and the OS version.
    static var current: DebugAppInfo {
        let info = Bundle.main.infoDictionary ?? [:]
        #if os(macOS)
            let system = "macOS"
        #else
            let system = "iOS"
        #endif
        return DebugAppInfo(
            appVersion: info["CFBundleShortVersionString"] as? String ?? "unknown",
            build: info["CFBundleVersion"] as? String ?? "unknown",
            buildSHA: info["LinUIBuildSHA"] as? String ?? "unknown",
            osVersion: "\(system) \(ProcessInfo.processInfo.operatingSystemVersionString)"
        )
    }
}
