import Foundation
import GitHubAPI
@testable import LinUIAgent
import LinUICore
import Testing

enum SuggestionFixtures {
    /// Settings with the agent on and the current privacy note acknowledged.
    static let activeSettings = AgentSettings(
        backend: .codexACP,
        isEnabled: true,
        acknowledgedPrivacyNote: AgentPrivacyNote.version
    )

    static func json(_ name: String) throws -> JSONValue {
        try JSONValue(data: agentFixture(name))
    }

    static func text(_ name: String) throws -> String {
        try #require(String(bytes: agentFixture(name), encoding: .utf8))
    }
}

final class SuggestionReply: @unchecked Sendable {
    private let lock = NSLock()
    private var text: String

    init(_ text: String) {
        self.text = text
    }

    var current: String {
        get { lock.withLock { text } }
        set { lock.withLock { text = newValue } }
    }
}

func agentFixture(_ name: String, file: String = #filePath) throws -> Data {
    let url = URL(fileURLWithPath: file).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/\(name)")
    return try Data(contentsOf: url)
}
