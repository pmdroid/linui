import GitHubAPI
import LinUIAgent
import LinUICore
import SwiftUI

/// The review suggestion above the diff: the verdict, confidence
/// and rationale, the drafted review, and inline comments to accept, edit
/// or dismiss, with Apply and Regenerate.
///
/// Nothing here submits. Apply fills the review bar's summary and
/// highlights the verdict's button; accepting a comment adds a pending
/// draft. Only the review bar's buttons send a review. With the agent off,
/// or before there is anything to show, the card isn't there and the pane
/// works as before.
struct ReviewSuggestionCard: View {
    var model: ReviewSuggestionModel
    var composer: PullRequestReviewComposer
    var showInDiff: (SuggestedReviewComment) -> Void
    @Binding var isExpanded: Bool

    var body: some View {
        switch model.phase {
        case .waitingForDiff, .agentOff, .lookingUp, .idle:
            EmptyView()
        case .generating, .ready:
            if let suggestion = model.suggestion {
                DisclosureGroup("Codex review", isExpanded: $isExpanded) {
                    card(suggestion)
                }
                .padding(.horizontal, 12)
            }
        case let .failed(failure):
            statusLine {
                Label(
                    "Couldn't suggest a review: \(failure.message)",
                    systemImage: "exclamationmark.triangle"
                )
                .foregroundStyle(LinUITheme.warning)
                .lineLimit(2)
                .help(failure.message)
                Spacer(minLength: 8)
                Button("Try Again") {
                    model.regenerate()
                }
                .disabled(!model.canRegenerate)
            }
        }
    }

    // MARK: States

    private func statusLine(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 8) {
            content()
        }
        .font(.callout)
        .controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    // MARK: Card

    private func card(_ suggestion: ReviewSuggestion) -> some View {
        let tint = suggestion.verdict.tint
        return VStack(alignment: .leading, spacing: 8) {
            header(suggestion, tint: tint)
            Text(suggestion.rationale)
                .font(.callout)
                .lineLimit(1)
                .help(suggestion.rationale)
                .textSelection(.enabled)
            if !isApplied(suggestion) {
                draftPreview(suggestion)
            }
            let sections = model.visibleSections
            if !sections.isEmpty {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(sections) { section in
                            SuggestedCommentSection(section: section, model: model, showInDiff: showInDiff)
                        }
                    }
                    .padding(1)
                }
                .frame(maxHeight: 240)
                .fixedSize(horizontal: false, vertical: true)
            }
            if suggestion.droppedComments > 0 {
                Text(droppedText(suggestion.droppedComments))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.06)))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(tint.opacity(0.45), lineWidth: 1)
        }
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(tint)
                .frame(width: 3)
                .clipShape(RoundedRectangle(cornerRadius: 1.5))
                .padding(.vertical, 1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private func header(_ suggestion: ReviewSuggestion, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "sparkles")
                .foregroundStyle(tint)
            Text("Suggest: \(suggestion.verdict.title)")
                .font(.headline)
            Text(suggestion.confidence.title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .foregroundStyle(tint)
                .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Spacer(minLength: 8)
            if model.isGenerating {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Text(origin)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Button {
                model.apply()
            } label: {
                Text(isApplied(suggestion) ? "Applied" : "Apply")
            }
            .disabled(isApplied(suggestion) || composer.isSubmitting)
            .help("Put the drafted review in the summary and highlight \(suggestion.verdict.title) "
                + "below. Nothing is sent until you press a button.")
            regenerateButton
        }
        .controlSize(.small)
    }

    private func draftPreview(_ suggestion: ReviewSuggestion) -> some View {
        Text(suggestion.body)
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(4)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(LinUITheme.card))
            .help("The drafted review. Apply puts it in the summary below.")
    }

    private var regenerateButton: some View {
        Button("Regenerate") {
            model.regenerate()
        }
        .disabled(!model.canRegenerate)
        .help(model.canRegenerate
            ? "Ask the agent for a new suggestion for this commit"
            : "Turn the agent on in Settings › Agent to make a new suggestion")
    }

    // MARK: Text

    /// True while the summary holds the drafted body and the verdict's
    /// button is highlighted.
    private func isApplied(_ suggestion: ReviewSuggestion) -> Bool {
        composer.preferredEvent == suggestion.verdict.event
            && composer.draft.trimmedSummary.contains(suggestion.body)
    }

    private var origin: String {
        let head = model.suggestionHead.map { " · \($0.prefix(7))" } ?? ""
        if model.engine.isSample {
            return "Sample\(head)"
        }
        return (model.isCached ? "Cached" : "New") + head
    }

    private func droppedText(_ count: Int) -> String {
        count == 1
            ? "1 suggested comment was left out: its line isn't in this diff."
            : "\(count) suggested comments were left out: their lines aren't in this diff."
    }
}

private struct SuggestedCommentSection: View {
    var section: ReviewSuggestionSection
    var model: ReviewSuggestionModel
    var showInDiff: (SuggestedReviewComment) -> Void

    @State private var isExpanded: Bool

    init(
        section: ReviewSuggestionSection,
        model: ReviewSuggestionModel,
        showInDiff: @escaping (SuggestedReviewComment) -> Void
    ) {
        self.section = section
        self.model = model
        self.showInDiff = showInDiff
        _isExpanded = State(initialValue: section.severity.startsExpanded)
    }

    var body: some View {
        VStack(spacing: 0) {
            SeveritySectionHeader(
                severity: section.severity,
                count: section.comments.count,
                isExpanded: $isExpanded
            )
            if isExpanded {
                ForEach(section.comments) { comment in
                    Divider()
                    SuggestedCommentRow(comment: comment, model: model, showInDiff: { showInDiff(comment) })
                }
            }
        }
        .background(LinUITheme.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(LinUITheme.hairline)
                .allowsHitTesting(false)
        }
    }
}

/// One suggested inline comment: where it goes, its text, and Accept, Edit
/// and Dismiss. Accepted, it is a pending draft under its line in the diff.
struct SuggestedCommentRow: View {
    var comment: SuggestedReviewComment
    var model: ReviewSuggestionModel

    var showInDiff: (() -> Void)?

    @State private var editedText: String?

    var body: some View {
        let state = model.state(of: comment.id)
        HStack(alignment: .top, spacing: 10) {
            if let showInDiff {
                Button(action: showInDiff) {
                    Text(comment.caption)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.head)
                        .foregroundStyle(LinUITheme.accent)
                }
                .buttonStyle(.plain)
                .help("Show \(comment.path) in Diff at \(comment.caption)")
            } else {
                Text(comment.severity.title).foregroundStyle(comment.severity.tint)
            }
            if let editedText {
                TextField("Comment", text: Binding(
                    get: { editedText },
                    set: { self.editedText = $0 }
                ), axis: .vertical)
                    .lineLimit(1 ... 6)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout)
            } else {
                Text(showInDiff == nil ? model.text(of: comment.id) : comment.displaySummary)
                    .font(.callout)
                    .lineLimit(showInDiff == nil ? nil : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(model.text(of: comment.id))
            }
            buttons(state)
        }
        .controlSize(.small)
        .padding(8)
    }

    private func buttons(_ state: ReviewSuggestionModel.CommentState) -> some View {
        HStack(spacing: 4) {
            if let editedText {
                Button("Save") {
                    model.edit(comment.id, body: editedText)
                    self.editedText = nil
                }
                .buttonStyle(.borderedProminent)
                Button("Cancel") {
                    self.editedText = nil
                }
            } else {
                if case .accepted = state {
                    Label("Added", systemImage: "checkmark")
                        .font(.caption)
                        .foregroundStyle(LinUITheme.tint(.green))
                        .help("Pending under its line in the diff. It's sent with your review.")
                } else {
                    Button("Accept") {
                        model.accept(comment.id)
                    }
                    .help("Add it as a pending comment on its line. Nothing is sent yet.")
                }
                Button("Edit") {
                    editedText = model.text(of: comment.id)
                }
                Button("Dismiss") {
                    model.dismiss(comment.id)
                }
                .help("Hide this comment, and remove its draft if you accepted it")
            }
        }
        .fixedSize()
    }
}
