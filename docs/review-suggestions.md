# Ask Codex for a PR review

The issue's Review tab, the Reviews pane, the PR window and review notifications all show the same diff and submission controls. Select **Ask Codex** to review the current PR head in the background. **Stop** cancels the run. You can keep reading the diff and drafting comments while it runs.

The setting under **Settings › Agent** defaults to off. When enabled, it can start a background run after you navigate to a review yourself. Opening a review notification always requires a click on **Ask Codex**.

## Working with suggestions

The result opens above the diff and groups findings by severity. Blocking findings suggest Request changes, other findings suggest Comment, and an empty list suggests Approve. The footer tags the suggested action. Select a finding's file and line to jump to the diff. Accept or edit it to add a draft comment. You can apply the proposed summary separately. To send your review, press **Comment**, **Request changes** or **Approve**.

When the PR gets new commits, reload the diff before using suggestions for the new head. The app caches suggestions by repository, PR number, head SHA and schema version in the ReviewSuggestions cache directory. The inbox reads cached verdicts for the current PR head.

## Data sent to Codex

The prompt includes PR metadata, commit messages, the linked Linear issue, checks, existing reviews and comments, and the numbered diff. It excludes credentials. The review stays pending until you submit it. The privacy notice remains at version 3 because the prompt removes generated context and adds no data categories.

Debug exports include the times to show the diff and finish Ask Codex.
