import Foundation

/// The review suggestion: Retry is Regenerate, and a steering note
/// ("make the review shorter") regenerates with the note. It still only
/// fills in the composer.
extension ReviewSuggestionModel: AgentRunHandling {
    public func retryAgentRun() {
        regenerate()
    }

    public var acceptsAgentSteering: Bool {
        true
    }

    public func steerAgentRun(_ note: String) {
        regenerate(steering: note)
    }
}
