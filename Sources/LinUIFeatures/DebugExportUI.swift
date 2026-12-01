import LinearAPI
import LinUICore
import SwiftUI

/// Saves or copies debug data for inbox rows. The macOS app sets it
/// (`DebugExportPanel` in Sources/LinUI owns the save panel and the
/// pasteboard); without it the row menu offers no debug items.
public struct DebugExportActions: Sendable {
    /// Exports the rows, in this order, to a zip the user picks.
    public var export: @MainActor @Sendable ([InboxItem.ID]) -> Void
    /// Copies one row's debug JSON to the clipboard.
    public var copy: @MainActor @Sendable (InboxItem.ID) -> Void

    public init(
        export: @escaping @MainActor @Sendable ([InboxItem.ID]) -> Void,
        copy: @escaping @MainActor @Sendable (InboxItem.ID) -> Void
    ) {
        self.export = export
        self.copy = copy
    }
}

public extension EnvironmentValues {
    @Entry var debugExport: DebugExportActions?
}

/// The row menu's debug items: Export Debug Data… for any selection, and
/// Copy Debug Data for one row.
struct DebugExportMenuItems: View {
    var actions: DebugExportActions
    /// The selected rows in list order.
    var ids: [InboxItem.ID]

    var body: some View {
        Button(exportTitle) {
            actions.export(ids)
        }
        .disabled(ids.isEmpty)
        if ids.count == 1, let id = ids.first {
            Button("Copy Debug Data") {
                actions.copy(id)
            }
        }
    }

    private var exportTitle: String {
        ids.count > 1 ? "Export Debug Data for \(ids.count) Notifications…" : "Export Debug Data…"
    }
}

/// Settings › Developer on: marks a row whose title, actor or body is
/// missing or one of LinUI's stand-ins. The tooltip lists the fields.
struct MissingDataBadge: View {
    var diagnosis: InboxItemDiagnosis

    var body: some View {
        Label("Missing data", systemImage: "exclamationmark.triangle.fill")
            .labelStyle(.titleAndIcon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(LinUITheme.warning)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(LinUITheme.warning.opacity(0.14)))
            .fixedSize()
            .help(diagnosis.summary)
            .accessibilityLabel("Missing data")
            .accessibilityHint(diagnosis.summary)
    }
}

/// Settings › General › Developer: debug capture, the Missing data badge,
/// and what debug exports may contain.
struct DeveloperSettingsSection: View {
    @AppStorage(DebugPreferences.developerModeKey)
    private var developerMode = DebugPreferences.developerModeDefault
    @AppStorage(DebugPreferences.hashPersonalDataKey)
    private var hashPersonalData = DebugPreferences.hashPersonalDataDefault
    @AppStorage(DebugPreferences.includeWorkspaceIDKey)
    private var includeWorkspaceID = DebugPreferences.includeWorkspaceIDDefault

    var body: some View {
        Section {
            Toggle("Capture inbox responses and mark rows with missing data", isOn: $developerMode)
            Toggle("Hash names and email addresses in debug exports", isOn: $hashPersonalData)
            Toggle("Include the workspace ID in debug exports", isOn: $includeWorkspaceID)
        } header: {
            Text("Developer")
        } footer: {
            Text("Capture keeps the last \(InboxResponseCapture.defaultCapacity) inbox responses in memory "
                + "(never on disk) until you turn it off. Without it, Export Debug Data… fetches the inbox again. "
                + "Exports never include tokens, Authorization headers or cookies.")
                .foregroundStyle(.secondary)
        }
    }
}
