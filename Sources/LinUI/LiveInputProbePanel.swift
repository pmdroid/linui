#if os(macOS)
    import AppKit
    import LinUICore
    import LinUIFeatures
    import SwiftUI
    import UniformTypeIdentifiers

    struct LiveInputProbePanel: View {
        static let windowID = "live-input-probe"

        /// The Live windows panel's frames, for their frame statistics.
        let appFrames: LiveWindowFrames
        @AppStorage(LiveInputTrace.showDiagnosticsKey) private var enabled = false

        var body: some View {
            if enabled {
                LiveInputProbeView(appFrames: appFrames)
            } else {
                ContentUnavailableView(
                    "Input Diagnostics Are Off", systemImage: "cursorarrow",
                    description: Text("Enable Show input diagnostics in Settings › Experimental.")
                )
            }
        }
    }

    private struct LiveInputProbeView: View {
        let appFrames: LiveWindowFrames
        @State private var frames = LiveWindowFrames()
        @State private var capture: ScreenCaptureBackend?
        @State private var content: LiveWindowContent?
        @State private var selected: UInt32?
        @State private var tier = LiveProbeTier.plainPID
        @State private var action = LiveProbeAction.click
        @State private var covered = false
        @State private var busy = false
        @State private var active = true
        @State private var status = "Refresh windows to begin."
        @State private var startPoint: CGPoint?
        @State private var endPoint: CGPoint?
        @State private var previewSize = CGSize.zero
        @State private var captureID = UUID().uuidString

        private var windows: [LiveWindowInfo] {
            content?.windows
                .filter { $0.layer == 0 && $0.pid != ProcessInfo.processInfo.processIdentifier } ?? []
        }

        private var imageSize: CGSize? {
            frames.frameSizes[captureID]
        }

        /// The capture's latest frame, for pixel comparisons.
        private var snapshot: CGImage? {
            frames.snapshot(for: captureID)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Picker("Window", selection: $selected) {
                        Text("Choose a window").tag(nil as UInt32?)
                        ForEach(windows) { window in
                            Text("\(appName(window.pid)) · \(window.title)").tag(Optional(window.id))
                        }
                    }
                    Button("Refresh Windows") { Task { await refresh() } }
                    Button("Accessibility…") { requestAccessibility() }
                }
                preview
                LiveFrameStatsView(probe: frames, probeID: captureID, app: appFrames)
                HStack {
                    Picker("Action", selection: $action) {
                        ForEach(LiveProbeAction.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Tier", selection: $tier) {
                        ForEach(LiveProbeTier.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Test point covered", isOn: $covered)
                }
                Text("Use a scratch window. Click the preview to aim, or drag in it to set both endpoints. "
                    + "Reset the target between trials and keep the mouse still while recording.")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Run Trial") { Task { await run() } }
                        .disabled(imageSize == nil || startPoint == nil ||
                            (action == .drag && endPoint == nil))
                        .keyboardShortcut(.return, modifiers: [.control])
                    Button("Export Report…", action: export)
                        .disabled(LiveInputProbeReport.rows.isEmpty)
                    Spacer()
                    if busy {
                        ProgressView().controlSize(.small)
                    }
                }
                Text(status)
                    .textSelection(.enabled)
            }
            .padding(16)
            .frame(minWidth: 720, minHeight: 510)
            .disabled(busy)
            .onAppear { active = true }
            .onDisappear {
                active = false
                let backend = capture
                let id = captureID
                Task { await backend?.stopStream(tileID: id) }
            }
            .task(id: selected) { await selectWindow() }
        }

        private var preview: some View {
            GeometryReader { proxy in
                ZStack {
                    Rectangle().fill(.quaternary)
                    if let image = frames.images[captureID] {
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                    } else if let imageSize {
                        LiveMetalPicture(tileID: captureID, frames: frames)
                            .aspectRatio(imageSize, contentMode: .fit)
                    }
                    if let startPoint {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(.white, .black)
                            .position(startPoint)
                    }
                    if let endPoint {
                        Image(systemName: "circle.fill")
                            .foregroundStyle(.white)
                            .position(endPoint)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                    startPoint = value.startLocation
                    endPoint = value.translation == .zero ? nil : value.location
                })
                .onChange(of: proxy.size, initial: true) { _, size in
                    previewSize = size
                    startPoint = nil
                    endPoint = nil
                }
                .accessibilityLabel("Target window preview")
            }
        }

        private func appName(_ pid: Int32) -> String {
            content?.apps.first { $0.pid == pid }?.name ?? "PID \(pid)"
        }

        private func requestAccessibility() {
            status = LiveInputPoster().requestAccessibility()
                ? "Accessibility is enabled."
                : "Allow Accessibility for LinUI in System Settings before testing native input."
        }

        private func refresh() async {
            let backend = capture ?? ScreenCaptureBackend(frames: frames)
            capture = backend
            guard backend.screenRecordingAllowed() || backend.requestScreenRecording() else {
                status = "Allow Screen Recording for LinUI in System Settings, then refresh."
                return
            }
            busy = true
            defer { busy = false }
            do {
                content = try await backend.content()
                if !windows.contains(where: { $0.id == selected }) {
                    selected = nil
                }
                status = "Choose a Finder, Safari, TextEdit, Terminal, Electron or Chrome window."
            } catch {
                status = error.localizedDescription
            }
        }

        private func selectWindow() async {
            guard let capture else { return }
            let previous = captureID
            let id = UUID().uuidString
            captureID = id
            startPoint = nil
            endPoint = nil
            await capture.stopStream(tileID: previous)
            guard !Task.isCancelled, let window = windows.first(where: { $0.id == selected }) else { return }
            let size = LivePixelSize.fitting(
                windowWidth: window.width, windowHeight: window.height, boxWidth: 1200, boxHeight: 800,
                scale: 1
            )
            let request = LiveStreamRequest(tileID: id, windowID: window.id, pid: window.pid, size: size)
            do {
                try await capture.startStream(request) { reason in
                    Task { @MainActor in
                        guard captureID == id else { return }
                        frames.end(id)
                        status = reason ?? "Capture ended."
                    }
                }
                if Task.isCancelled || !active {
                    await capture.stopStream(tileID: id)
                }
            } catch {
                if captureID == id {
                    status = error.localizedDescription
                }
            }
        }

        private func run() async {
            guard let imageSize, let startPoint, let window = windows.first(where: { $0.id == selected }),
                  let info = LiveInputPoster.currentWindow(window.id),
                  info["kCGWindowOwnerPID"] as? Int32 == window.pid,
                  let frame = LiveInputPoster.windowBounds(info)
            else {
                status = "The target window is no longer available. Refresh windows and select it again."
                return
            }
            let geometry = LiveStreamGeometry(
                viewSize: previewSize, windowSize: frame.size,
                imageSize: imageSize
            )
            let viewPoints = [startPoint] + (action == .drag ? [endPoint].compactMap(\.self) : [])
            let points = viewPoints.compactMap { geometry.windowPoint(at: $0) }
            guard points.count == viewPoints.count, let point = points.first else {
                status = "Aim inside the captured window."
                return
            }
            busy = true
            defer { busy = false }
            let target = LiveInputTarget(
                pid: window.pid,
                windowID: window.id,
                frame: frame,
                delivery: .background
            )
            let global = points.map { CGPoint(x: frame.minX + $0.x, y: frame.minY + $0.y) }
            let state = await observeTrial(
                action.events(at: point, end: points.dropFirst().first), target: target, point: global[0]
            )
            LiveInputProbeReport.rows.append(.init(
                app: appName(window.pid), bundleID: content?.apps.first { $0.pid == window.pid }?.bundleID,
                pid: window.pid, windowID: window.id, action: action.rawValue, tier: tier.rawValue,
                condition: covered ? "background-covered-point" : "background-exposed-point",
                viewPoints: viewPoints, windowPoints: points, globalPoints: global,
                delivery: state.delivery.description, result: state.result, cursorMoved: state.cursorMoved,
                linUIStayedFrontmost: state.frontmost, baselineChangedPixelFraction: state.baselineDiff,
                changedPixelFraction: state.diff, frameStats: frames.stats[captureID]
            ))
            status = "\(state.result) · \(state.delivery.description) · \(LiveInputProbeReport.rows.count) recorded"
        }

        private struct Observation {
            var delivery: LiveInputResult = .skipped("trial-precondition")
            var result = "Inconclusive"
            var cursorMoved = false
            var frontmost = true
            var baselineDiff: Double?
            var diff: Double?
        }

        private func observeTrial(_ events: [LiveInputEvent], target: LiveInputTarget, point: CGPoint)
            async -> Observation
        {
            var state = Observation()
            let cursor = NSEvent.mouseLocation
            let hit = LiveInputPoster().pointerLocation(
                CGPoint(x: point.x - target.frame.minX, y: point.y - target.frame.minY), target: target
            )
            state.frontmost = NSApp.isActive
            guard state.frontmost, hit.point != nil, (hit.reason == "target-covered") == covered else {
                state.delivery = .skipped("frontmost-or-coverage-mismatch")
                return state
            }
            let baseline = LiveInputProbeReport.pixels(snapshot)
            try? await Task.sleep(for: .milliseconds(350))
            let before = LiveInputProbeReport.pixels(snapshot)
            state.baselineDiff = LiveInputProbeReport.diff(baseline, before)
            let monitor = Task { @MainActor in
                var moved = false
                var frontmost = true
                while !Task.isCancelled {
                    moved = moved || NSEvent.mouseLocation != cursor
                    frontmost = frontmost && NSApp.isActive
                    try? await Task.sleep(for: .milliseconds(10))
                }
                return (moved, frontmost)
            }
            if active, NSEvent.mouseLocation == cursor, NSApp.isActive {
                state.delivery = await LiveInputProbe().send(
                    events,
                    action: action,
                    tier: tier,
                    target: target
                )
                try? await Task.sleep(for: .milliseconds(650))
            }
            monitor.cancel()
            let (moved, frontmost) = await monitor.value
            state.cursorMoved = moved || NSEvent.mouseLocation != cursor
            state.frontmost = frontmost && NSApp.isActive
            state.diff = LiveInputProbeReport.diff(before, LiveInputProbeReport.pixels(snapshot))
            switch state.delivery {
            case .skipped: state.result = "Skipped"
            case .failed: state.result = "Delivery failed"
            case .queued: state.result = "Delivery unconfirmed"
            case .ok:
                if !state.frontmost || state.cursorMoved {
                    state.result = "Focus or cursor changed"
                } else if let baselineDiff = state.baselineDiff, baselineDiff <= 0.001,
                          let diff = state.diff
                {
                    state.result = diff > 0.001 ? "Frame changed" : "No visible response"
                }
            }
            return state
        }

        private func export() {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "live-input-report.json"
            panel.allowedContentTypes = [.json]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try LiveInputProbeReport.data().write(to: url, options: .atomic)
            } catch {
                status = error.localizedDescription
            }
        }
    }

    struct LiveInputProbeCommand: View {
        @Environment(\.openWindow) private var openWindow
        @AppStorage(LiveInputTrace.showDiagnosticsKey) private var enabled = false

        var body: some View {
            if enabled {
                Button("Live Input Diagnostics…") { openWindow(id: LiveInputProbePanel.windowID) }
            }
        }
    }
#endif
