import Foundation
import Observation
#if canImport(os)
    import os
#endif

@MainActor
@Observable
public final class LiveInputTrace {
    public struct Entry {
        public let tileID: String
        public let summary: String
        public let line: String
    }

    public struct Context: Sendable {
        public let tileID: String
        public let app: String
        public let windowID: UInt32?

        public init(tileID: String, app: String, windowID: UInt32?) {
            self.tileID = tileID
            self.app = app
            self.windowID = windowID
        }
    }

    public static let shared = LiveInputTrace()
    public static let showDiagnosticsKey = "experimental.liveWindows.showInputDiagnostics"
    private static let capacity = 200
    #if canImport(os)
        private static let logger = Logger(subsystem: "com.pmdroid.linui", category: "live-input")
    #endif

    public private(set) var entries: [Entry] = []

    public init() {}

    public func record(
        _ event: LiveInputEvent,
        context: Context,
        globalPoint: CGPoint? = nil,
        tier: LiveInputTier? = nil,
        result: LiveInputResult,
        skips: [String] = [],
        before: String = "unavailable",
        after: String = "unavailable"
    ) {
        let kind = String(describing: event.kind).prefix { $0 != "(" }
        let summary = "\(kind) · \(tier?.rawValue ?? "—") · \(result)"
        let windowID = context.windowID.map { String($0) } ?? "—"
        let line = "\(Date.now.ISO8601Format()) tile=\(context.tileID) app=\(context.app) window=\(windowID) "
            + "event=\(kind) point=\(Self.point(event.windowPoint)) global=\(Self.point(globalPoint)) "
            + "tier=\(tier?.rawValue ?? "—") result=\(result) skips=\(skips.joined(separator: ",")) "
            + "before=\(before) after=\(after)"
        #if canImport(os)
            Self.logger.info("\(line, privacy: .public)")
        #endif
        entries.append(Entry(tileID: context.tileID, summary: summary, line: line))
        if entries.count > Self.capacity {
            entries.removeFirst()
        }
    }

    public var export: String {
        entries.map(\.line).joined(separator: "\n")
    }

    public static func point(_ point: CGPoint?) -> String {
        point.map { "(\($0.x),\($0.y))" } ?? "—"
    }
}
