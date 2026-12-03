#if os(macOS)
    import LinUICore
    import SwiftUI

    /// Settings › Experimental (macOS). The app puts its
    /// `LiveWindowsController` in the environment; previews without one show a
    /// placeholder.
    struct ExperimentalSettingsTab: View {
        @Environment(LiveWindowsController.self) private var liveWindows: LiveWindowsController?

        var body: some View {
            if let liveWindows {
                ExperimentalSettingsView(liveWindows: liveWindows)
            } else {
                Text("Experimental features are not set up in this window.")
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
    }

    /// Live windows: the switch (off by default), Screen Recording, the
    /// watched apps and the privacy note.
    struct ExperimentalSettingsView: View {
        let liveWindows: LiveWindowsController
        @State private var addsApp = false

        var body: some View {
            Form {
                Section {
                    Toggle("Show live windows next to the inbox", isOn: Binding(
                        get: { liveWindows.isArmed },
                        set: { liveWindows.setArmed($0) }
                    ))
                } header: {
                    Text("Live windows")
                } footer: {
                    Text(LiveWindowsCopy.summary)
                        .foregroundStyle(.secondary)
                }
                if liveWindows.isArmed, liveWindows.permission != .granted {
                    Section {
                        LiveWindowsPermissionView(liveWindows: liveWindows)
                    }
                }
                linksSection
                if liveWindows.isArmed {
                    LiveWindowsInteractionSection(liveWindows: liveWindows)
                }
                appsSection
                Section {
                    Text(LiveWindowsCopy.privacyNote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Privacy")
                }
            }
            .formStyle(.grouped)
            .sheet(isPresented: $addsApp) {
                AddWatchedAppSheet { name, bundleID in
                    liveWindows.addWatchedApp(name: name, bundleID: bundleID)
                }
            }
        }

        private var linksSection: some View {
            Section {
                Toggle("Open links in embedded Chrome", isOn: Binding(
                    get: { liveWindows.isArmed && liveWindows.opensLinksInChrome },
                    set: { liveWindows.setOpensLinksInChrome($0) }
                ))
                .disabled(!liveWindows.isArmed)
            } header: {
                Text("Links")
            } footer: {
                Text(LiveWindowsCopy.linksNote)
                    .foregroundStyle(.secondary)
            }
        }

        private var appsSection: some View {
            Section {
                ForEach(liveWindows.watchedApps) { app in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.title)
                            Text(app.bundleID ?? "Matched by name")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            liveWindows.removeWatchedApp(id: app.id)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Stop watching \(app.title)")
                        .accessibilityLabel("Remove \(app.title)")
                    }
                }
                HStack {
                    Button("Add App…") {
                        addsApp = true
                    }
                    Spacer()
                    Button("Restore Defaults") {
                        liveWindows.restoreDefaultApps()
                    }
                    .disabled(liveWindows.watchedApps == WatchedApp.defaults)
                }
            } header: {
                Text("Watched apps")
            } footer: {
                Text("A bundle id is matched first; without one, or when no running app has it, "
                    + "the app name is. When several apps match, the panel asks which one.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Adds a watched app by name and/or bundle id.
    private struct AddWatchedAppSheet: View {
        /// Returns false when the app can't be added (empty or already watched).
        let onAdd: (String, String?) -> Bool
        @Environment(\.dismiss) private var dismiss
        @State private var name = ""
        @State private var bundleID = ""
        @State private var rejected = false

        var body: some View {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text("Grok Bot"))
                    TextField("Bundle ID", text: $bundleID, prompt: Text("com.example.app (optional)"))
                } header: {
                    Text("Watch another app")
                } footer: {
                    if rejected {
                        Text("Enter a name or a bundle id of an app that isn't watched yet.")
                            .foregroundStyle(.orange)
                    }
                }
            }
            .formStyle(.grouped)
            .frame(width: 380)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        if onAdd(name, bundleID) {
                            dismiss()
                        } else {
                            rejected = true
                        }
                    }
                }
            }
        }
    }

    /// Why LinUI needs Screen Recording, with the buttons to allow it. Shown
    /// in Settings › Experimental and in the panel while it isn't allowed.
    struct LiveWindowsPermissionView: View {
        let liveWindows: LiveWindowsController
        @Environment(\.openURL) private var openURL

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Label(title, systemImage: "rectangle.dashed.badge.record")
                    .font(.headline)
                Text(LiveWindowsCopy.permissionReason)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if liveWindows.permission == .notRequested {
                        Button("Allow Screen Recording…") {
                            liveWindows.requestPermission()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Button("Open System Settings") {
                        openURL(LiveWindowsCopy.screenRecordingSettingsURL)
                    }
                    if liveWindows.permission == .denied {
                        Button("Check Again") {
                            liveWindows.retry()
                        }
                    }
                }
                if liveWindows.permission == .denied {
                    Text("Turn on LinUI under Screen & System Audio Recording. "
                        + "macOS may ask you to quit and reopen LinUI afterwards.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        private var title: String {
            liveWindows.permission == .denied
                ? "Screen Recording is off for LinUI"
                : "LinUI needs Screen Recording"
        }
    }

    /// Accessibility, which clicking and typing in a picture needs, and how
    /// events are delivered. Shown while the switch is on; checking doesn't
    /// prompt.
    private struct LiveWindowsInteractionSection: View {
        let liveWindows: LiveWindowsController
        @Environment(\.openURL) private var openURL

        @AppStorage(LiveCDPInput.enabledKey) private var exactBrowserInput = false
        @AppStorage(LiveInputTrace.showDiagnosticsKey) private var showInputDiagnostics = false

        var body: some View {
            Section {
                LabeledContent("Accessibility") {
                    Text(status)
                        .foregroundStyle(.secondary)
                }
                Toggle("Allow brief focus switch", isOn: Binding(
                    get: { liveWindows.inputDelivery == .allowBriefFocusSwitch },
                    set: { liveWindows.setInputDelivery($0 ? .allowBriefFocusSwitch : .background) }
                ))
                Toggle("Exact browser input (CDP)", isOn: $exactBrowserInput)
                if exactBrowserInput {
                    Text("Links opened in Live windows use a separate Chrome profile with its own sign-ins. "
                        + "Electron apps need to be relaunched with local remote debugging enabled.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Show input diagnostics", isOn: $showInputDiagnostics)
                if showInputDiagnostics {
                    LiveInputTuningToggles()
                }
                Button("Open Accessibility Settings") {
                    openURL(LiveWindowsCopy.accessibilitySettingsURL)
                }
            } header: {
                Text("Interaction")
            } footer: {
                Text(LiveWindowsCopy.interactionNote)
                    .foregroundStyle(.secondary)
            }
            .onAppear {
                liveWindows.checkInputPermission()
            }
        }

        private var status: String {
            switch liveWindows.inputPermission {
            case .granted:
                "Allowed: clicks and keys in a picture go to its window"
            case .denied:
                "Off: pictures are view-only"
            case .notRequested, .unknown:
                "Asked the first time you click in a picture"
            }
        }
    }

    /// The words Settings and the panel use.
    enum LiveWindowsCopy {
        static let summary = "Experimental. Shows live pictures of Google Chrome, Grok Bot and the other "
            + "apps below in a panel beside the issue, so you can watch and use them while you review. "
            + "Click a picture to click, scroll and type in that window; Esc gives the keyboard back. "
            + "Pop a picture out into a floating window that stays on top."

        static let interactionNote = "Live windows send input to the source app in the background. "
            + "When background click routing is unavailable, Allow brief focus switch lets LinUI bring the "
            + "source window forward, click it, and restore focus and the pointer. "
            + "Menus and pop-ups appear at the source window."

        static func accessibilityReason(_ app: String) -> String {
            "To send your clicks, scrolls and typing in this picture to \(app), LinUI needs Accessibility. "
                + "macOS asks once; you can turn it off in System Settings › Privacy & Security › "
                + "Accessibility. Without it the picture stays view-only and a click brings \(app) forward."
        }

        /// System Settings › Privacy & Security › Accessibility.
        static let accessibilitySettingsURL = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        )!

        static let linksNote = "Links you click in LinUI open in Google Chrome in the background and show "
            + "in the panel, so you stay in LinUI. ⌘-click opens the default browser; ⌥-click opens "
            + "in the panel even with this off. Without Chrome, links open in the default browser."

        static let permissionReason = "LinUI needs Screen Recording to show a live picture of the chosen "
            + "windows inside LinUI. It doesn't record to disk and doesn't send frames off this Mac."

        static let privacyNote = "Off by default. When on, LinUI captures only the chosen window of each "
            + "watched app, about 15 times a second (60 while you interact with it), at the size it is "
            + "shown. Frames are drawn and dropped; they are never saved or sent anywhere. Capture stops "
            + "when the panel is collapsed or closed, when LinUI isn't the active app, when an app is "
            + "hidden, and when this switch is off. A popped-out window keeps capturing while it is "
            + "visible. Clicks and keys go only to the window you are interacting with."

        /// System Settings › Privacy & Security › Screen & System Audio Recording.
        static let screenRecordingSettingsURL = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        )!
    }
#endif
