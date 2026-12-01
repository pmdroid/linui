import Foundation

/// The Review tab's Guide: Retry is Regenerate, and a steering note
/// regenerates with the note in the prompt.
extension ReviewGuideModel: AgentRunHandling {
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

/// Triage: Retry triages again now, ignoring the failure backoff. It takes
/// no steering notes; Settings › Agent's "What I care about right now" does
/// that for every pass.
extension TriageCoordinator: AgentRunHandling {
    public func retryAgentRun() {
        retry()
    }

    public var acceptsAgentSteering: Bool {
        false
    }

    public func steerAgentRun(_: String) {}
}
