#if os(macOS)
    import AppKit
    import Foundation
    import LinearAPI
    import LinUICore
    import LinUIFeatures
    import UniformTypeIdentifiers

    /// The row menu's Export Debug Data… and Copy Debug Data, and Help ›
    /// Export Debug Bundle…. `AppInbox` gathers the rows, cache, responses
    /// and logs; `InboxDebugExporter` redacts them into a zip, which is
    /// saved where the user picks in an `NSSavePanel`.
    @MainActor
    enum DebugExportPanel {
        static func actions(for inbox: AppInbox) -> DebugExportActions {
            DebugExportActions(
                export: { ids in
                    Self.export(inbox: inbox, itemIDs: ids)
                },
                copy: { id in
                    Self.copy(inbox: inbox, itemID: id)
                }
            )
        }

        /// - Parameter itemIDs: rows in export order; nil exports the whole inbox.
        static func export(inbox: AppInbox, itemIDs: [InboxItem.ID]?) {
            Task {
                guard let input = await inbox.debugExportInput(itemIDs: itemIDs) else {
                    return
                }
                do {
                    let liveReport = LiveInputProbeReport.rows.isEmpty ? nil : try LiveInputProbeReport.data()
                    let (name, data) = try await Task.detached(priority: .userInitiated) {
                        var bundle = try InboxDebugExporter.bundle(input)
                        if let liveReport {
                            bundle.files.append(.init(path: "live-input-report.json", data: liveReport))
                        }
                        return (bundle.suggestedFilename, bundle.zipData())
                    }.value
                    Self.save(data, suggestedName: name, rows: input.items.count)
                } catch {
                    Self.showError(error)
                }
            }
        }

        static func copy(inbox: AppInbox, itemID: InboxItem.ID) {
            Task {
                guard let input = await inbox.debugExportInput(itemIDs: [itemID]) else {
                    return
                }
                do {
                    let text = try await Task.detached(priority: .userInitiated) {
                        try InboxDebugExporter.clipboardText(input)
                    }.value
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(text, forType: .string)
                } catch {
                    Self.showError(error)
                }
            }
        }

        private static func save(_ data: Data, suggestedName: String, rows: Int) {
            let panel = NSSavePanel()
            panel.title = "Export Debug Data"
            panel.message = "\(rows == 1 ? "1 notification" : "\(rows) notifications"). "
                + "Tokens, Authorization headers and cookies are removed."
            panel.nameFieldStringValue = suggestedName
            panel.allowedContentTypes = [.zip]
            panel.canCreateDirectories = true
            // Help › Export Debug Bundle… can run with only the menu bar extra open.
            NSApp.activate()
            guard panel.runModal() == .OK, let url = panel.url else {
                return
            }
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                showError(error)
            }
        }

        private static func showError(_ error: any Error) {
            let alert = NSAlert()
            alert.messageText = "Couldn't export debug data"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
#endif
