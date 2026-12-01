# Review suggestions

PAS-3082. When a pull request is open in the Review pane (an issue's Review tab, the Reviews bucket, and the pull request notification detail from PAS-3080 (`PullRequestNotificationView`), all through `InlinePullRequestReview` and `PullRequestDiffPane`), the agent suggests what to do with it and drafts the review: a verdict (Approve, Comment or Request changes) with a confidence and a one-line rationale, a review body in the reviewer's voice, and optional inline comments. It uses the same agent, opt-in, store and composer as the Guide ([guided-review.md](guided-review.md)). There is no second backend and no second composer.

**It never submits.** Making, storing, applying or accepting a suggestion only fills in `PullRequestReviewComposer`. Only pressing Comment, Request changes or Approve in the review bar calls `composer.submit`, which posts to GitHub. `ReviewSuggestionModelTests` check this against a submitter that records every call.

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
  "verdict": "approve",
  "confidence": "high",
  "rationale": "Clean swap to clock ordering; tests cover the equal-clock path.",
  "body": "Looks right. Equal clocks go through .concurrent and merge. Approving.",
  "comments": [
    { "path": "Sources/Sync/ConflictResolver.swift", "line": 47, "side": "RIGHT", "body": "…" },
    { "path": "Sources/Sync/ConflictResolver.swift", "hunk": 1, "body": "…" }
  ]
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `verdict` | `approve`, `comment`, `request_changes`, `none` | `none`: nothing useful to say. Stored like any answer, but shows no icon and fills nothing in. |
| `confidence` | `low`, `medium`, `high` | |
| `rationale` | string | Required unless `none`. Clipped to 200 characters. Rows use it as the icon's tooltip. |
| `body` | string | Required unless `none`. Clipped to 2,000 characters. Goes into the review summary. |
| `comments` | array, at most 10 | Required, may be empty. |
| `comments[].path` | string | Exactly as in the diff. |
| `comments[].line` | integer | From the numbered patch: `R12` is line 12 on `RIGHT`, `L12` on `LEFT`. |
| `comments[].side` | `RIGHT` or `LEFT` | Default `RIGHT`. |
| `comments[].hunk` | integer | Instead of `line`: the comment goes on that hunk's first changed line. |
| `comments[].body` | string | Clipped to 1,000 characters. |

`ReviewSuggestionSchema.version` (now 1) is stored in each suggestion and is part of its cache key.

### Checks

A reply that breaks the schema (an unknown verdict or confidence, a missing rationale or body, a comment without a path or body, a line that isn't a positive whole number, a side that isn't `RIGHT`/`LEFT`) gets one follow-up in the same session listing the problems (`ReviewSuggestionPrompt.correction`). If that one fails too, the result is `.failed(.invalidSuggestion)`. There is never a partial suggestion.

Inline comments are then anchored: the path must be a changed file, and the line must be one the diff shows on that side (`PullRequestFileDiff.contains`, the same check `unplacedComments` uses before GitHub would reject a review). A comment that doesn't resolve is dropped and counted in `droppedComments`. It is never moved to a nearby line. The card says how many were left out.

## The prompt

Instructions, then: the pull request (as for a Guide, plus author and state), the linked Linear issue, commits, **CI checks** (passed, failed and running counts from `diff.checks`), the **Guide** for this head if there is one (overview, sections, risks), **existing reviews** (author, verdict, first 600 characters, up to 20) and **existing review comments** (file, line, author, first 400 characters, up to 40 threads), then every changed file with its patch numbered by line (`R47 +added`, `L42 -removed`, `R48  context`), up to 12,000 characters per file and 120,000 per prompt. Low-signal files go without their patch. The instructions ask for a concise first-person body with no greeting, praise padding, emojis or headings.

No tokens are sent. The agent can't write to Linear or GitHub. `AgentPrivacyNote` went to version 3 because existing reviews, review comments and CI results weren't covered before. Until the new note is accepted, the agent stays off for triage, Guides and suggestions.

## When a suggestion is made

`ReviewSuggestionModel.update(diff:settings:guide:waitForGuide:)` follows the pane (`PullRequestDiffPane.suggestionTrigger`):

- **Agent off** (`AgentSettings.isActive` false, or no backend): nothing is read or sent, no card shows, and the composer is left alone. Turning the agent off hides a shown suggestion.
- **Stored for this head**: shown without asking the agent (`isCached`). Suggestions live in `GuideStore` next to the Guide: `GuideCacheKey.suggestion(pullRequest:headSHA:)` has the Guide's key shape with `ReviewSuggestionSchema.version`, and `FileGuideStore` writes `owner~repo~number~sha~vN.suggestion.json` beside the Guide's file. Sign-out deletes them with the Caches folder.
- **Nothing stored**: once the Guide for this head has settled (`waitForGuide` while it is being looked up or made), the agent is asked once and only a valid suggestion is stored. A failure shows "Couldn't suggest a review" with Try Again, and isn't retried on its own for the same head.
- **A new push**: the old head's suggestion is hidden, never shown for code it wasn't made from, and one is looked up or made for the new head.
- **Regenerate** asks again and replaces the shown and stored suggestion.

The sample workspace uses `ReviewSuggestionEngine.sample()`, offline, with nothing stored.

## Filling in the composer

- **Apply** puts the body in the review summary (after anything already written there) and highlights the verdict's button on `ReviewSubmitBar` (`composer.preferredEvent`). Any button can still be pressed, and the text stays editable.
- When a suggestion arrives and the composer is empty, it is applied automatically, once per head. `ReviewSuggestionApplyMarks` remembers the head under `account.github.reviewSuggestionApplied.*` (deleted on sign-out), so a review that was submitted or cleared isn't filled in again on the next open.
- **Accept** adds an inline comment as a pending draft on its line. **Edit** changes its text (the draft's text once accepted). **Dismiss** hides it and drops its draft. A draft discarded in the diff shows as dismissed.
- Submitting clears the highlight with the summary.

## Inbox and menu bar icon

`GuideSummaryCoordinator` already finds each inbox row's pull request and head. In the same pass it reads the suggestion stored for that head and publishes `badges`: `checkmark.circle` (Approve, green), `text.bubble` (Comment, blue), `exclamationmark.triangle` (Request changes, orange), with the rationale as `.help` and in the accessibility label (`ReviewVerdictIcon`). `InboxRow` shows the icon after the time, and so does `MenuBarRow` in the menu bar popover. There is no icon while the agent is off, without a suggestion for the current head, for a `none` verdict, or on rows that aren't about a pull request. The inbox never asks for a suggestion itself. When the Review pane stores one, `suggestionSaved(for:)` takes that head as current and refreshes the rows. Like Guide lines, the icons need a signed-in workspace and a GitHub account, so the sample workspace's rows have none.
