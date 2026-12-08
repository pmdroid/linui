import AppKit
import LinUICore
import LinUIFeatures
import SwiftUI

@MainActor
@Observable
public final class AppWindowSwitch {
    private let current: AppSwitchTarget
    private var companionURL: URL?

    public init(current: AppSwitchTarget) {
        self.current = current
        refreshAvailability()
    }

    public func canOpen(_ target: AppSwitchTarget) -> Bool {
        target == current || companionURL != nil
    }

    private func refreshAvailability() {
        let companion: AppSwitchTarget = current == .inbox ? .agents : .inbox
        companionURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: companion.bundleID)
    }

    public func open(_ target: AppSwitchTarget) {
        refreshAvailability()
        let applicationURL = target == current ? Bundle.main.bundleURL : companionURL
        let frame = target == current ? nil : (NSApp.keyWindow ?? NSApp.mainWindow)?.frame
        guard let applicationURL, let url = target.switchURL(frame: frame) else { return }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: applicationURL, configuration: configuration)
    }

    public func titleBar(inboxUnread: Int, agentsAwaitingInput: Int) -> AppTitleBarSwitch {
        AppTitleBarSwitch(
            current: current,
            unread: inboxUnread,
            awaitingInput: agentsAwaitingInput,
            canOpen: canOpen,
            open: open
        )
    }

    public func receive(in content: some View, onActivity: @escaping (Bool) -> Void) -> some View {
        content.modifier(ReceiveAppWindowSwitch(
            target: current,
            refreshAvailability: refreshAvailability,
            onActivity: onActivity
        ))
    }
}

public struct AppWindowSwitchCommands: Commands {
    private let windowSwitch: AppWindowSwitch

    public init(_ windowSwitch: AppWindowSwitch) {
        self.windowSwitch = windowSwitch
    }

    public var body: some Commands {
        CommandGroup(after: .windowArrangement) {
            command(.inbox, shortcut: "1")
            command(.agents, shortcut: "2")
        }
    }

    private func command(_ target: AppSwitchTarget, shortcut: KeyEquivalent) -> some View {
        Button(target.title) { windowSwitch.open(target) }
            .keyboardShortcut(shortcut, modifiers: [.control, .command])
            .disabled(!windowSwitch.canOpen(target))
    }
}

private struct ReceiveAppWindowSwitch: ViewModifier {
    let target: AppSwitchTarget
    let refreshAvailability: () -> Void
    let onActivity: (Bool) -> Void
    @State private var request: WindowRequest?

    func body(content: Content) -> some View {
        content
            .background(WindowReceiver(request: request))
            .onOpenURL { url in
                guard target.isSwitchURL(url) else { return }
                request = WindowRequest(frame: target.windowFrame(from: url))
            }
            .onAppear {
                refreshAvailability()
                onActivity(NSApp.isActive)
            }
            .onReceive(NotificationCenter.default
                .publisher(for: NSApplication.didBecomeActiveNotification))
            { _ in
                refreshAvailability()
                onActivity(true)
            }
            .onReceive(NotificationCenter.default
                .publisher(for: NSApplication.didResignActiveNotification))
            { _ in
                onActivity(false)
            }
    }
}

private struct WindowRequest {
    let id = UUID()
    let frame: CGRect?
}

private struct WindowReceiver: NSViewRepresentable {
    let request: WindowRequest?

    func makeNSView(context _: Context) -> ReceiverView {
        ReceiverView()
    }

    func updateNSView(_ view: ReceiverView, context _: Context) {
        view.receive(request)
    }

    final class ReceiverView: NSView {
        private var request: WindowRequest?
        private var appliedRequestID: UUID?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleRequest()
        }

        func receive(_ request: WindowRequest?) {
            guard self.request?.id != request?.id else { return }
            self.request = request
            scheduleRequest()
        }

        private func scheduleRequest() {
            guard request != nil, window != nil else { return }
            // Resizing the window can trigger layout, so wait for SwiftUI's current update to finish.
            Task { @MainActor [weak self] in self?.applyRequest() }
        }

        private func applyRequest() {
            guard let window, let request, request.id != appliedRequestID else { return }
            appliedRequestID = request.id
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            if let frame = request.frame {
                window.setFrame(frame, display: true)
            }
            window.makeKeyAndOrderFront(nil)
        }
    }
}
