import Foundation

public enum LiveInputTier: String, CaseIterable, Sendable {
    case auto, cdp, ax, skylight, pid, hid
    case scrollKeys = "scroll:keys"

    public static let defaultsKey = "experimental.liveWindows.inputTier"
}

public enum LiveInputResult: Equatable, Sendable, CustomStringConvertible {
    case ok
    case queued
    case skipped(String)
    case failed(String)

    /// Whether the event was handed to a tier. Not proof the target reacted.
    public var isDelivered: Bool {
        switch self {
        case .ok, .queued: true
        case .skipped, .failed: false
        }
    }

    public var description: String {
        switch self {
        case .ok: "ok"
        case .queued: "queued"
        case let .skipped(reason): "skipped:\(reason)"
        case let .failed(reason): "failed:\(reason)"
        }
    }
}

@MainActor
public enum LiveInputRouter {
    public struct Tier {
        public let id: LiveInputTier
        public let canHandle: () -> String?
        public let post: () -> LiveInputResult

        public init(
            id: LiveInputTier,
            canHandle: @escaping () -> String?,
            post: @escaping () -> LiveInputResult
        ) {
            self.id = id
            self.canHandle = canHandle
            self.post = post
        }
    }

    public struct Decision: Equatable, Sendable {
        public let tier: LiveInputTier?
        public let result: LiveInputResult
        public let skips: [String]
    }

    public static func route(_ selection: LiveInputTier, through tiers: [Tier]) -> Decision {
        let candidates = selection == .auto ? tiers : tiers.filter { $0.id == selection }
        guard !candidates.isEmpty else {
            return Decision(
                tier: selection == .auto ? nil : selection,
                result: .skipped("tier-unavailable"),
                skips: []
            )
        }
        var skips: [String] = []
        for tier in candidates {
            if let reason = tier.canHandle() {
                skips.append("\(tier.id.rawValue):\(reason)")
                continue
            }
            return Decision(tier: tier.id, result: tier.post(), skips: skips)
        }
        return Decision(tier: nil, result: .skipped("no-eligible-tier"), skips: skips)
    }
}

public extension LiveInputRouter {
    /// A short line for the picture's footer when a click or scroll could
    /// not be delivered, so it never looks like a silent no-op. Nil when the
    /// event was handed to a tier.
    static func undeliveredMessage(_ result: LiveInputResult, skips: [String]) -> String? {
        let reason: String
        switch result {
        case .ok, .queued:
            return nil
        case let .skipped(value), let .failed(value):
            reason = value
        }
        // Not an attempt to deliver: the picture wasn't being interacted with.
        if reason == "tile-not-interacting" || reason == "live-windows-off" {
            return nil
        }
        if reason == "letterbox" {
            return "Not delivered: outside the captured window"
        }
        let reasons = [reason] + skips
            .map { $0.split(separator: ":", maxSplits: 1).last.map(String.init) ?? $0 }
        if reasons.contains("accessibility-not-granted") {
            return "Not delivered: LinUI needs Accessibility"
        }
        if reasons.contains("target-not-on-screen") {
            return "Not delivered: the window isn't on screen"
        }
        if reasons.contains("point-outside-window") {
            return "Not delivered: the point is outside the window"
        }
        if reasons.contains("focus-switch-disabled") {
            return "Not delivered in the background · Allow brief focus switch in Settings"
        }
        return "Not delivered (\(reason))"
    }
}
