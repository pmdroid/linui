import Foundation

/// Where a generation is, for the Guide tab's progress line. A large pull
/// request is split into parts (`GuideChunking`); each part reports its own
/// `waitingForAgent` and `writing`, then the parts are merged.
public enum GuideProgress: Equatable, Sendable {
    case startingAgent
    /// The pull request's `files` are split into `parts` prompts.
    case splitting(files: Int, parts: Int)
    /// A prompt for `part` is sent; `attempt` 2 and later are corrections.
    case waitingForAgent(part: Int, of: Int, attempt: Int)
    /// The agent is writing its reply for `part`. `section` is the kind of
    /// the section it is on, nil before the first one.
    case writing(part: Int, of: Int, section: GuideSectionKind?)
    case validating
    /// The parts' Guides are merged into one.
    case merging(parts: Int)
}

/// Reads a Guide reply while the agent streams it, and tells which section
/// kind it is writing, from the last `"kind": "…"` seen. It keeps only a
/// short tail of the text, so a long reply costs nothing extra.
struct GuideReplyWatcher {
    /// Longer than `"kind" : "supporting"` with some spacing, so a key cut
    /// between two chunks is still found.
    private static let tailLength = 64

    private var tail = ""
    private(set) var hasStarted = false
    private(set) var section: GuideSectionKind?

    /// Takes the next piece of the reply. Returns true when what the
    /// watcher reports changed.
    mutating func receive(_ text: String) -> Bool {
        let before = (hasStarted, section)
        hasStarted = true
        let window = tail + text
        if let kind = Self.lastKind(in: window) {
            section = kind
        }
        tail = String(window.suffix(Self.tailLength))
        return before != (hasStarted, section)
    }

    /// The value of the last complete `"kind": "<kind>"` in `text`.
    static func lastKind(in text: String) -> GuideSectionKind? {
        var searchEnd = text.endIndex
        while let key = text
            .range(of: #""kind""#, options: .backwards, range: text.startIndex ..< searchEnd)
        {
            if let kind = value(after: key.upperBound, in: text) {
                return kind
            }
            searchEnd = key.lowerBound
        }
        return nil
    }

    private static func value(after start: String.Index, in text: String) -> GuideSectionKind? {
        var rest = text[start...].drop { $0 == " " || $0 == "\n" || $0 == "\t" }
        guard rest.first == ":" else {
            return nil
        }
        rest = rest.dropFirst().drop { $0 == " " || $0 == "\n" || $0 == "\t" }
        guard rest.first == "\"" else {
            return nil
        }
        rest = rest.dropFirst()
        guard let close = rest.firstIndex(of: "\"") else {
            return nil
        }
        return GuideSectionKind(rawValue: String(rest[..<close]).lowercased())
    }
}

/// Feeds streamed reply text to a `GuideReplyWatcher` and reports
/// `.writing` when what it sees changes. Text arrives on the agent's actor.
final class GuideWritingReporter: @unchecked Sendable {
    private let lock = NSLock()
    private var watcher = GuideReplyWatcher()
    private let part: Int
    private let parts: Int
    private let progress: @Sendable (GuideProgress) -> Void

    init(part: Int, of parts: Int, progress: @escaping @Sendable (GuideProgress) -> Void) {
        self.part = part
        self.parts = parts
        self.progress = progress
    }

    func receive(_ text: String) {
        lock.lock()
        let changed = watcher.receive(text)
        let section = watcher.section
        lock.unlock()
        if changed {
            progress(.writing(part: part, of: parts, section: section))
        }
    }
}
