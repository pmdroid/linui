import LinUICore
import SwiftUI

/// The Settings window (⌘,). Choices are stored in UserDefaults, so they
/// persist across launches; `MainWindow` applies poll changes to the running
/// scheduler.
public struct SettingsView: View {
    enum Tab: String {
        case general
        case notifications
        case filters
        case agent
        case accounts
        /// macOS only: Live windows (PAS-3085).
        case experimental

        /// Where the selected tab is stored. Setting it before opening
        /// Settings opens that tab (the Muted bucket's Edit Rules…).
        static let storageKey = "settings.selectedTab"
    }

    private let session: AuthSession
    @AppStorage(Tab.storageKey) private var tab = Tab.general

    public init(session: AuthSession) {
        self.session = session
    }

    public var body: some View {
        #if os(macOS)
            TabView(selection: $tab) {
                GeneralSettingsView()
                    .tabItem { Label("General", systemImage: "gearshape") }
                    .tag(Tab.general)
                NotificationsSettingsTab()
                    .tabItem { Label("Notifications", systemImage: "bell.badge") }
                    .tag(Tab.notifications)
                FiltersSettingsTab()
                    .tabItem { Label("Filters", systemImage: "line.3.horizontal.decrease.circle") }
                    .tag(Tab.filters)
                AgentSettingsTab()
                    .tabItem { Label("Agent", systemImage: "sparkles") }
                    .tag(Tab.agent)
                AccountsSettingsView(session: session)
                    .tabItem { Label("Accounts", systemImage: "person.crop.circle") }
                    .tag(Tab.accounts)
                ExperimentalSettingsTab()
                    .tabItem { Label("Experimental", systemImage: "testtube.2") }
                    .tag(Tab.experimental)
            }
            // No vertical fixedSize: the app gives every tab one height
            // within the screen and long tabs scroll (PAS-3081). Growing to
            // the selected tab's full height pushed Settings › Agent past the
            // bottom of a laptop display.
            .frame(width: 480)
        #else
            SettingsSheet(session: session)
        #endif
    }
}

#if os(iOS)
    /// Settings on iPhone and iPad: a sheet with the same pages as the Mac
    /// window's tabs.
    struct SettingsSheet: View {
        let session: AuthSession
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            NavigationStack {
                List {
                    NavigationLink {
                        GeneralSettingsView()
                            .navigationTitle("General")
                    } label: {
                        Label("General", systemImage: "gearshape")
                    }
                    NavigationLink {
                        NotificationsSettingsTab()
                            .navigationTitle("Notifications")
                    } label: {
                        Label("Notifications", systemImage: "bell.badge")
                    }
                    NavigationLink {
                        FiltersSettingsTab()
                            .navigationTitle("Filters")
                    } label: {
                        Label("Filters", systemImage: "line.3.horizontal.decrease.circle")
                    }
                    NavigationLink {
                        AccountsSettingsView(session: session)
                            .navigationTitle("Accounts")
                    } label: {
                        Label("Accounts", systemImage: "person.crop.circle")
                    }
                }
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            dismiss()
                        }
                    }
                }
            }
        }
    }
#endif

/// Appearance, poll intervals, inbox behaviour and, on macOS, Open at Login.
struct GeneralSettingsView: View {
    @AppStorage(AppearancePreference.storageKey)
    private var appearance = AppearancePreference.defaultValue
    @AppStorage(PollSettings.activeIntervalKey)
    private var activeSeconds = PollConfiguration.default.activeInterval
    @AppStorage(PollSettings.inactiveIntervalKey)
    private var inactiveSeconds = PollConfiguration.default.inactiveInterval
    @AppStorage(InboxPreferences.autoMarkReadKey)
    private var autoMarkRead = InboxPreferences.autoMarkReadDefault
    #if os(macOS)
        @State private var launchAtLogin = LaunchAtLogin()
    #endif

    var body: some View {
        Form {
            #if os(macOS)
                startupSection
            #endif
            appearanceSection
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
            Section {
                Toggle("Mark notifications as read when opened", isOn: $autoMarkRead)
            } header: {
                Text("Inbox")
            }
            #if os(macOS)
                DeveloperSettingsSection()
            #endif
        }
        .formStyle(.grouped)
    }

    private var appearanceSection: some View {
        Section {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppearancePreference.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.segmented)
        } footer: {
            Text(appearanceFooter)
                .foregroundStyle(.secondary)
        }
    }

    private var appearanceFooter: String {
        #if os(macOS)
            "System follows Light or Dark in System Settings › Appearance, also while LinUI is open."
        #else
            "System follows Light or Dark in Settings › Display & Brightness."
        #endif
    }

    #if os(macOS)
        private var startupSection: some View {
            Section {
                Toggle("Open LinUI at login", isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.setEnabled($0) }
                ))
                if launchAtLogin.status == .requiresApproval {
                    HStack {
                        Text("Allow LinUI in Login Items to finish turning this on.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items…") {
                            launchAtLogin.openLoginItemsSettings()
                        }
                    }
                }
                if let error = launchAtLogin.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Startup")
            } footer: {
                Text("Closing the window keeps LinUI checking your inbox from the menu bar. "
                    + "Quit it from the menu bar icon.")
                    .foregroundStyle(.secondary)
            }
            .onAppear {
                launchAtLogin.refresh()
            }
        }
    #endif
}

/// Local notification settings. The app puts its `InboxNotifier` in the
/// environment; previews without one show a placeholder.
struct NotificationsSettingsTab: View {
    @Environment(InboxNotifier.self) private var notifier: InboxNotifier?

    var body: some View {
        if let notifier {
            NotificationSettingsView(notifier: notifier)
        } else {
            Text("Notifications are not set up in this window.")
                .foregroundStyle(.secondary)
                .padding()
        }
    }
}

#Preview("General") {
    GeneralSettingsView()
        .frame(width: 480)
}
