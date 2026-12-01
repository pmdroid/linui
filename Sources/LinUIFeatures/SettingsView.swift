import LinUICore
import SwiftUI

/// The Settings window. Poll intervals are stored in UserDefaults and
/// `MainWindow` applies changes to the running scheduler.
public struct SettingsView: View {
    @AppStorage(PollSettings.activeIntervalKey)
    private var activeSeconds = PollConfiguration.default.activeInterval
    @AppStorage(PollSettings.inactiveIntervalKey)
    private var inactiveSeconds = PollConfiguration.default.inactiveInterval

    public init() {}

    public var body: some View {
        Form {
            Section {
                Picker("While LinUI is active", selection: $activeSeconds) {
                    ForEach(PollConfiguration.activeIntervalChoices, id: \.self) { seconds in
                        Text(PollSettings.label(for: seconds)).tag(seconds)
                    }
                }
                Picker("In the background", selection: $inactiveSeconds) {
                    ForEach(PollConfiguration.inactiveIntervalChoices, id: \.self) { seconds in
                        Text(PollSettings.label(for: seconds)).tag(seconds)
                    }
                }
            } header: {
                Text("Check the inbox every")
            } footer: {
                Text(PollSettings.budgetNote(activeSeconds: activeSeconds))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview("Settings") {
    SettingsView()
}
