import Foundation
import GitHubAPI
import Observation

/// The review suggestion card's state for one pull request review.
///
/// Looks up cached suggestions when the review opens. Generation starts on request.
@MainActor
@Observable
public final class ReviewSuggestionModel {
    public enum Phase: Equatable, Sendable {
        case waitingForDiff
        case lookingUp
        case agentOff(GuideAgentOffReason)
        /// Waiting for the Guide to settle before asking.
        case idle
        case generating
        case ready
        case failed(ReviewSuggestionFailure)
    }

    /// What happened to one suggested inline comment.
    public enum CommentState: Equatable, Sendable {
        case pending
        /// Added to the composer as this draft.
        case accepted(DraftReviewComment.ID)
        case dismissed
    }

    public private(set) var phase: Phase = .waitingForDiff
    /// The suggestion for the loaded head, if there is one.
    public private(set) var suggestion: ReviewSuggestion?
    /// The head `suggestion` was made for.
    public private(set) var suggestionHead: String?
    /// True when `suggestion` was read from the store.
    public private(set) var isCached = false
    private var commentStates: [SuggestedReviewComment.ID: CommentState] = [:]

    public let engine: ReviewSuggestionEngine
    public var linkedIssue: GuideLinkedIssue?
    /// Called after a suggestion is stored, so inbox rows can show its icon.
    @ObservationIgnored public var onSaved: @MainActor (ReviewSuggestionCacheKey) -> Void = { _ in }

    @ObservationIgnored private let composer: PullRequestReviewComposer?
    @ObservationIgnored private let store: (any ReviewSuggestionStore)?
    @ObservationIgnored private let loadContext: @Sendable (PullRequestRef, String?) async
        -> ReviewSuggestionContext
    @ObservationIgnored private let marks: ReviewSuggestionApplyMarks?
    private var diff: PullRequestDiff?
    @ObservationIgnored private var settings = AgentSettings()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var lookedUpHead: String??
    @ObservationIgnored private var isLookingUp = false
    @ObservationIgnored private var lookupToken = 0
    /// The head this model already filled the composer in for.
    @ObservationIgnored private var appliedHead: String?

    /// - Parameters:
    ///   - composer: the review's pending drafts, which `apply()` and
    ///     accepted comments fill in. Nil leaves them alone (previews).
    ///   - store: where suggestions are cached. Nil keeps
    ///     nothing (the sample workspace).
    ///   - marks: where "already filled in for this head" is kept. Nil
    ///     remembers it for this model only.
    public init(
        engine: ReviewSuggestionEngine,
        composer: PullRequestReviewComposer?,
        linkedIssue: GuideLinkedIssue? = nil,
        store: (any ReviewSuggestionStore)? = nil,
        marks: ReviewSuggestionApplyMarks? = nil,
        loadContext: @escaping @Sendable (PullRequestRef, String?) async
            -> ReviewSuggestionContext = { _, _ in
                ReviewSuggestionContext()
            }
    ) {
        self.engine = engine
        self.composer = composer
        self.linkedIssue = linkedIssue
        self.store = engine.isSample ? nil : store
        self.marks = engine.isSample ? nil : marks
        self.loadContext = loadContext
    }

    public var isGenerating: Bool {
        phase == .generating
    }

    public var isBusy: Bool {
        isGenerating || isLookingUp
    }

    /// Whether Ask Codex or Regenerate would run: there is a diff and the agent is on.
    public var canRegenerate: Bool {
        diff != nil && engine.offReason(settings) == nil && !isBusy
    }

    /// The suggestion's comments that weren't dismissed, with their state.
    public var visibleComments: [SuggestedReviewComment] {
        suggestion?.comments.filter { state(of: $0.id) != .dismissed } ?? []
    }

    public var visibleSections: [ReviewSuggestionSection] {
        ReviewSuggestionSection.grouped(visibleComments, fileOrder: diff?.files.map(\.id) ?? [])
    }

    /// A comment's state. An accepted comment whose draft was discarded
    /// elsewhere (in the diff, or Discard…) reads as dismissed.
    public func state(of id: SuggestedReviewComment.ID) -> CommentState {
        let state = commentStates[id] ?? .pending
        if case let .accepted(draftID) = state, let composer,
           !composer.draft.comments.contains(where: { $0.id == draftID })
        {
            return .dismissed
        }
        return state
    }

    /// The comment's text: its draft's once accepted (and maybe edited).
    public func text(of id: SuggestedReviewComment.ID) -> String {
        if case let .accepted(draftID) = state(of: id),
           let draft = composer?.draft.comments.first(where: { $0.id == draftID })
        {
            return draft.body
        }
        return suggestion?.comments.first { $0.id == id }?.body ?? ""
    }

    /// Looks up a suggestion for the loaded head without starting an agent run.
    public func update(diff newDiff: PullRequestDiff?, settings newSettings: AgentSettings) {
        settings = newSettings
        guard let newDiff else {
            cancel()
            lookupToken += 1
            isLookingUp = false
            lookedUpHead = nil
            diff = nil
            clearSuggestion()
            phase = .waitingForDiff
            return
        }
        if diff != newDiff {
            if diff?.ref != newDiff.ref || !Self.sameHead(diff?.metadata.headSHA, newDiff.metadata.headSHA) {
                // A new push: the old head's suggestion no longer applies.
                cancel()
                lookedUpHead = nil
                clearSuggestion()
                phase = .idle
            }
            diff = newDiff
            engine.runs?.register(self, for: AgentJob.suggestion(newDiff.ref.key).target)
        }
        resolve()
    }

    /// Asks again for the loaded head. Only a valid suggestion replaces the
    /// shown and stored one. Does nothing while the agent is off.
    /// - Parameter steering: the reviewer's note from the Agent sessions
    ///   panel, sent with the prompt.
    public func regenerate(steering: String? = nil) {
        guard let diff, engine.offReason(settings) == nil, !isLookingUp else {
            return
        }
        cancel()
        start(diff, steering: steering)
    }

    public func cancel() {
        task?.cancel()
        task = nil
        generation += 1
        if isGenerating {
            phase = suggestion == nil ? .idle : .ready
        }
    }

    /// Waits for the store read and any generation. For tests.
    public func waitUntilSettled() async {
        for _ in 0 ..< 1000 where isBusy {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: Filling in the composer

    /// Puts the body in the review summary and highlights the verdict's
    /// button. A summary the user wrote is kept, with the body after it.
    /// Never submits.
    public func apply() {
        guard let composer, let suggestion else {
            return
        }
        composer.preferredEvent = suggestion.verdict.event
        let current = composer.draft.trimmedSummary
        if current.isEmpty {
            composer.summary = suggestion.body
        } else if !current.contains(suggestion.body) {
            composer.summary = current + "\n\n" + suggestion.body
        }
        if let suggestionHead {
            marks?.markApplied(suggestionHead, for: composer.ref)
        }
        appliedHead = suggestionHead
    }

    /// Adds the comment, or `body` in its place, as a pending draft on its line.
    public func accept(_ id: SuggestedReviewComment.ID, body: String? = nil) {
        guard let composer, state(of: id) == .pending,
              let comment = suggestion?.comments.first(where: { $0.id == id }),
              let draft = composer.addDraft(body ?? comment.body, path: comment.path, anchor: comment.anchor)
        else {
            return
        }
        commentStates[id] = .accepted(draft.id)
    }

    /// Changes the comment's text: its draft's when accepted, else accepts
    /// it with `body`. A blank body dismisses it.
    public func edit(_ id: SuggestedReviewComment.ID, body: String) {
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            dismiss(id)
            return
        }
        switch state(of: id) {
        case let .accepted(draftID):
            composer?.updateComment(draftID, body: body)
        case .pending:
            accept(id, body: body)
        case .dismissed:
            break
        }
    }

    /// Hides the comment, and drops its draft when it was accepted.
    public func dismiss(_ id: SuggestedReviewComment.ID) {
        if case let .accepted(draftID) = state(of: id) {
            composer?.discardComment(draftID)
        }
        commentStates[id] = .dismissed
    }

    /// Fills in an untouched composer once per head.
    private func applyIfUntouched() {
        guard let composer, let head = suggestionHead, suggestion != nil,
              composer.draft.isEmpty, composer.preferredEvent == nil, !composer.isSubmitting,
              appliedHead != head, marks?.appliedHead(for: composer.ref) != head
        else {
            return
        }
        apply()
    }

    // MARK: Deciding

    private func resolve() {
        guard let diff else {
            return
        }
        if let reason = engine.offReason(settings) {
            // Nothing is read or sent, and no card shows.
            cancel()
            lookupToken += 1
            isLookingUp = false
            lookedUpHead = nil
            clearSuggestion()
            phase = .agentOff(reason)
            return
        }
        let head = diff.metadata.headSHA
        if lookedUpHead != .some(head) {
            lookUp(diff)
        }
        if isGenerating {
            return
        }
        if suggestion != nil {
            phase = .ready
            return
        }
        if isLookingUp {
            phase = .lookingUp
            return
        }
        if case .failed = phase {
            return
        }
        phase = .idle
    }

    private func lookUp(_ diff: PullRequestDiff) {
        let head = diff.metadata.headSHA
        lookedUpHead = .some(head)
        lookupToken += 1
        let token = lookupToken
        guard let store, let head else {
            isLookingUp = false
            return
        }
        isLookingUp = true
        let key = ReviewSuggestionCacheKey(pullRequest: diff.ref.key, headSHA: head)
        Task {
            let found = await store.suggestion(for: key)
            self.finishLookUp(found, token: token)
        }
    }

    private func finishLookUp(_ found: StoredReviewSuggestion?, token: Int) {
        guard token == lookupToken else {
            return
        }
        isLookingUp = false
        if let found, suggestion == nil, Self.sameHead(found.key.headSHA, diff?.metadata.headSHA) {
            install(found.suggestion, head: found.key.headSHA, cached: true)
        }
        resolve()
    }

    // MARK: Generating

    private func start(_ diff: PullRequestDiff, steering: String? = nil) {
        generation += 1
        let token = generation
        let settings = settings
        let engine = engine
        let store = store
        let loadContext = loadContext
        let input = ReviewSuggestionInput(diff: diff, issue: linkedIssue, steering: steering)
        phase = .generating
        task = Task {
            let context = await loadContext(diff.ref, diff.metadata.headSHA)
            guard !Task.isCancelled else { return }
            var full = input
            full.commits = context.commits
            let result = await engine.run(full, settings)
            guard !Task.isCancelled else { return }
            var savedKey: ReviewSuggestionCacheKey?
            if case let .ready(suggestion) = result, let store, let head = diff.metadata.headSHA {
                let key = ReviewSuggestionCacheKey(pullRequest: diff.ref.key, headSHA: head)
                await store.saveSuggestion(suggestion, for: key)
                savedKey = key
            }
            self.finish(result, for: diff, token: token, savedKey: savedKey)
        }
    }

    private func finish(
        _ result: ReviewSuggestionResult,
        for madeFor: PullRequestDiff,
        token: Int,
        savedKey: ReviewSuggestionCacheKey?
    ) {
        if let savedKey {
            onSaved(savedKey)
        }
        guard token == generation else {
            return
        }
        task = nil
        let isCurrent = Self.sameHead(madeFor.metadata.headSHA, diff?.metadata.headSHA)
        switch result {
        case let .ready(made):
            if isCurrent {
                install(made, head: madeFor.metadata.headSHA, cached: false)
            }
            phase = suggestion == nil ? .idle : .ready
        case let .agentOff(reason):
            phase = .agentOff(reason)
        case let .failed(failure):
            phase = .failed(failure)
        }
        if !isCurrent {
            resolve()
        }
    }

    private func install(_ made: ReviewSuggestion, head: String?, cached: Bool) {
        if let composer, let previous = suggestion, composer.preferredEvent == previous.verdict.event {
            composer.preferredEvent = made.verdict.event
        }
        suggestion = made
        suggestionHead = head
        isCached = cached
        commentStates = [:]
        // A comment accepted earlier (same file, line and text) shows as accepted.
        for comment in made.comments {
            if let draft = composer?.draft.comments.first(where: {
                $0.path == comment.path && $0.anchor == comment.anchor && $0.body == comment.body
            }) {
                commentStates[comment.id] = .accepted(draft.id)
            }
        }
        if !isGenerating {
            phase = .ready
        }
        applyIfUntouched()
    }

    private func clearSuggestion() {
        suggestion = nil
        suggestionHead = nil
        isCached = false
        commentStates = [:]
    }

    private static func sameHead(_ lhs: String?, _ rhs: String?) -> Bool {
        lhs?.lowercased() == rhs?.lowercased()
    }
}
