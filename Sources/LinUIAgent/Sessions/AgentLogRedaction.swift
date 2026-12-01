import Foundation

/// Takes pull request code out of a transcript before it is saved, so saved
/// agent logs don't become a leftover copy of the pull request.
///
/// - Prompt context bodies (the diff, description, commits, comments) are
///   dropped; their titles and size stay.
/// - Fenced code blocks and unified diff hunks in any text are replaced by a
///   line saying how many lines were left out.
/// - Long tool call output keeps its first line only.
///
/// Settings › Agent's "Keep diffs in saved agent logs" turns this off.
public enum AgentLogRedaction {
    /// Tool call output longer than this keeps only its first line.
    public static let toolOutputLimit = 280

    public static func redact(_ transcript: AgentTranscript) -> AgentTranscript {
        AgentTranscript(entries: transcript.entries.map(redact), usage: transcript.usage)
    }

    static func redact(_ entry: AgentTranscript.Entry) -> AgentTranscript.Entry {
        switch entry {
        case let .prompt(record):
            return .prompt(redact(record))
        case let .steering(text):
            return .steering(redactCode(text))
        case let .message(text):
            return .message(redactCode(text))
        case let .thought(text):
            return .thought(redactCode(text))
        case var .toolCall(call):
            call.output = call.output.map(redactToolOutput)
            return .toolCall(call)
        case .permission, .plan, .notice:
            return entry
        }
    }

    static func redact(_ record: AgentPromptRecord) -> AgentPromptRecord {
        var redacted = record
        redacted.instructions = redactCode(record.instructions)
        redacted.redactedCharacters += record.context.reduce(0) { $0 + $1.body.count }
        redacted.context = record.context.map { AgentPromptRecord.Item(title: $0.title, body: "") }
        return redacted
    }

    static func redactToolOutput(_ output: String) -> String {
        guard output.count > toolOutputLimit else {
            return redactCode(output)
        }
        let firstLine = output.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let kept = firstLine.count > 120 ? String(firstLine.prefix(120)) + "…" : firstLine
        let left = output.count - kept.count
        return redactCode(kept) + "\n[\(left) characters redacted]"
    }

    /// Replaces ``` / ~~~ fences and diff hunks (from a `diff --git`,
    /// `--- a/`, `+++` or `@@` header through its `+`, `-`, ` ` and `\`
    /// lines).
    public static func redactCode(_ text: String) -> String {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        var output: [String] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if let fence = fenceMarker(line) {
                var end = index + 1
                while end < lines.count, !lines[end].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    end += 1
                }
                let hidden = max(0, min(end, lines.count) - index - 1)
                output.append(fence)
                output.append("[\(hidden) \(hidden == 1 ? "line" : "lines") of code redacted]")
                output.append(fence)
                index = min(end + 1, lines.count)
                continue
            }
            if isDiffHeader(line) {
                var end = index + 1
                while end < lines.count, isDiffHeader(lines[end]) || isDiffBody(lines[end]) {
                    end += 1
                }
                let hidden = end - index
                output.append("[\(hidden) \(hidden == 1 ? "line" : "lines") of diff redacted]")
                index = end
                continue
            }
            output.append(line)
            index += 1
        }
        return output.joined(separator: "\n")
    }

    private static func fenceMarker(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("```") {
            return "```"
        }
        if trimmed.hasPrefix("~~~") {
            return "~~~"
        }
        return nil
    }

    private static func isDiffHeader(_ line: String) -> Bool {
        line.hasPrefix("diff --git ") || line.hasPrefix("@@ ") || line.hasPrefix("+++ ")
            || line.hasPrefix("--- a/") || line.hasPrefix("--- /dev/null")
    }

    private static func isDiffBody(_ line: String) -> Bool {
        line.hasPrefix("+") || line.hasPrefix("-") || line.hasPrefix(" ") || line.hasPrefix("\\")
    }
}
