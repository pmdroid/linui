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
