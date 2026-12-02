# Review suggestions

The review-request notification and the Review pane share a Codex suggestion card above the diff. It shows a suggested action, confidence, a one-line rationale, a review draft, and inline comments.

The card groups comments into Blocking, Should fix, Questions, Nit / optional, and Other. Each section shows its count and expands or collapses independently. Nit / optional and Other start collapsed. Within a section, comments follow the diff's file order, then line number. Click a comment's location to scroll the diff to that line.

A blocking comment makes the suggested action Request changes. Any other comments make it Comment. An empty comment list makes it Approve. The card, sticky footer’s suggested tag and highlight, and inbox and menu bar badges all use this derived action.

Apply and Accept fill in the composer. Pressing Comment, Request changes, or Approve in the review bar posts the review to GitHub.

## Code

Foundation-only, in `Sources/LinUIAgent/ReviewSuggestion`, tested on Linux:

| File | What it is |
| --- | --- |
| `ReviewSuggestion.swift` | `ReviewSuggestion`, `ReviewVerdict` (with its `ReviewEvent` and SF Symbol), `ReviewConfidence`, `SuggestedReviewComment`, and `ReviewSuggestionBadge` for rows. |
| `ReviewSuggestionSchema.swift` | The JSON Schema sent as `AgentPrompt.outputSchema`, its `version`, and the text limits. |
| `ReviewSuggestionValidator.swift` | Turns the reply into a suggestion or rejects it, and anchors inline comments to the diff. |
| `ReviewSuggestionPrompt.swift` | `ReviewSuggestionInput`, the instructions, and the context sent. |
| `ReviewSuggestionGenerator.swift` | One session, one correction, `.agentOff` / `.ready` / `.failed`; and `ReviewSuggestionEngine` (agent or sample). |
| `ReviewSuggestionModel.swift` | The card's state: store lookup, generation, Regenerate, Apply, and Accept / Edit / Dismiss per inline comment. |
| `ReviewSuggestionContext.swift` | Commits loaded for the prompt, and the "already filled in for this head" marks. |
| `SampleReviewSuggestion.swift` | The sample workspace's suggestion for ARC-482, so the card works offline. |

CI status comes from `PullRequestDiff.checks`, which the diff already loads for the summary bar (PAS-3080). In GitHubAPI, `PullRequestReviewDraft.event` / `PullRequestReviewComposer.preferredEvent` is the highlighted button, and `addDraft` adds an accepted comment without closing the open line editor.

## The JSON the agent writes

```json
{
  "confidence": "high",
  "rationale": "One question remains about the retry limit.",
  "body": "Is the increase to five retries intentional?",
  "comments": [
    {
      "severity": "question",
      "path": "Sources/Sync/ConflictResolver.swift",
      "line": 97,
      "side": "RIGHT",
      "summary": "Is the increase to five retries intentional?",
      "body": "The retry limit changes from three to five. Does this change the retry budget?"
    }
  ]
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `confidence` | `low`, `medium`, `high` | |
| `rationale` | string | Clipped to 200 characters. Also used as the badge tooltip. |
| `body` | string | Clipped to 2,000 characters. Goes into the review summary. |
| `comments` | array, at most 10 | Required, may be empty. |
| `comments[].severity` | `blocking`, `should_fix`, `question`, `nit` | The output schema requires it. The reader puts missing and unknown values in Other. |
| `comments[].summary` | string | Optional. The card clips it to one line of up to 120 characters and uses the first line of the body when it is missing. |
| `comments[].path` | string | Exactly as in the diff. |
| `comments[].line` | integer | From the numbered patch. `R12` is line 12 on `RIGHT`, and `L12` is on `LEFT`. |
| `comments[].side` | `RIGHT` or `LEFT` | Default `RIGHT`. |
| `comments[].hunk` | integer | Alternative to `line`. The comment goes on the hunk's first changed line. |
| `comments[].body` | string | Clipped to 1,000 characters. Accept and Edit use the full comment body. |

Version 2 is part of the suggestion cache key. The next review open generates a new suggestion when only a version 1 entry exists. The reader ignores legacy `verdict` fields.

### Checks

The reader accepts JSON wrapped in prose or a Markdown fence. When a reply uses Markdown findings headed by `path:line`, the reader recovers their bodies and puts them in Other. Replies that lack usable locations or have invalid required fields get one correction in the same session. If the correction also fails, the card offers Try Again.

The validator checks each comment against the changed file and the line on the requested side. It counts comments it cannot anchor in `droppedComments`, and the card reports how many it left out.

## The prompt

Instructions, then: the pull request (including author and state), the linked Linear issue, commits, **CI checks** (passed, failed and running counts from `diff.checks`), **existing reviews** (author, verdict, first 600 characters, up to 20) and **existing review comments** (file, line, author, first 400 characters, up to 40 threads), then every changed file with its patch numbered by line (`R47 +added`, `L42 -removed`, `R48  context`), up to 12,000 characters per file and 120,000 per prompt. Low-signal files go without their patch. The instructions ask for a concise first-person body with no greeting, praise padding, emojis or headings.

No tokens are sent. The agent can't write to Linear or GitHub. `AgentPrivacyNote` went to version 3 because existing reviews, review comments and CI results weren't covered before. Until the new note is accepted, the agent stays off for Guides and review suggestions.

## When a suggestion is made

`ReviewSuggestionModel.update(diff:settings:)` follows the pane (`PullRequestDiffPane.suggestionTrigger`):

- **Agent off** (`AgentSettings.isActive` false, or no backend): nothing is read or sent, no card shows, and the composer is left alone. Turning the agent off hides a shown suggestion.
- **Stored for this head** appears immediately after cache lookup. The key includes the pull request, head SHA, and schema version. Files live under `Caches/<bundle id>/ReviewSuggestions`. Sign-out clears the app cache.
- **Ask Codex** starts a background run on a cache miss. The diff remains usable, and the card appears when the suggestion is ready. A failed run offers Try Again.
- **A new push**: the old head's suggestion is hidden, never shown for code it wasn't made from, and the cache is checked for the new head.
- **Regenerate** asks again and replaces the shown and stored suggestion.

The sample workspace uses `ReviewSuggestionEngine.sample()`, offline, with nothing stored.

## Filling in the composer

- **Apply** puts the body in the review summary (after anything already written there) and highlights the verdict's button on `ReviewSubmitBar` (`composer.preferredEvent`). Any button can still be pressed, and the text stays editable.
- When a suggestion arrives and the composer is empty, it is applied automatically, once per head. `ReviewSuggestionApplyMarks` remembers the head under `account.github.reviewSuggestionApplied.*` (deleted on sign-out), so a review that was submitted or cleared isn't filled in again on the next open.
- **Accept** adds an inline comment as a pending draft on its line. **Edit** changes its text (the draft's text once accepted). **Dismiss** hides it and drops its draft. A draft discarded in the diff shows as dismissed.
- Submitting clears the highlight with the summary.

## Inbox and menu bar icon

`GuideSummaryCoordinator` already finds each inbox row's pull request and head. In the same pass it reads the suggestion stored for that head and publishes `badges`: `checkmark.circle` (Approve, green), `text.bubble` (Comment, blue), `exclamationmark.triangle` (Request changes, orange), with the rationale as `.help` and in the accessibility label (`ReviewVerdictIcon`). `InboxRow` shows the icon after the time, and so does `MenuBarRow` in the menu bar popover. There is no icon while the agent is off, without a suggestion for the current head, or on rows that aren't about a pull request. The inbox never asks for a suggestion itself. When the Review pane stores one, `suggestionSaved(for:)` takes that head as current and refreshes the rows. Like Guide lines, the icons need a signed-in workspace and a GitHub account, so the sample workspace's rows have none.
