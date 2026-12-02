import SwiftUI

/// Opens Settings › Agent.
struct AgentSettingsButton: View {
    @AppStorage(SettingsView.Tab.storageKey) private var settingsTab = SettingsView.Tab.general
    @Environment(\.openLinUISettings) private var openLinUISettings
    #if os(macOS)
        @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        Button("Agent Settings…") {
            settingsTab = .agent
            #if os(macOS)
                openSettings()
            #else
                openLinUISettings?()
            #endif
        }
        .help("Open Settings › Agent")
    }
}
