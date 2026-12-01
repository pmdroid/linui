# Guided review: the Guide

PAS-3074. Linear's guided review has no API LinUI can call ([guided-review-spike.md](guided-review-spike.md)), so LinUI makes its own Guide with the agent the user already set up for triage. This page documents the Guide's JSON, the prompt, the checks, and the Review tab's Guide tab (PAS-3076), with stored, regenerated and chunked Guides (PAS-3077).

A Guide groups a pull request's changed files into ordered sections, so a reviewer reads the change by what it does instead of file by file:

| Order | `kind` | What goes in it | `collapsedByDefault` |
| --- | --- | --- | --- |
| 1 | `core` | The change the pull request exists for. Usually one section, sometimes two or three. | always `false` |
| 2 | `supporting` | Code that adapts to or wires up the core change: call sites, plumbing, renames, moved files, assets, docs. | the agent's call |
| 3 | `tests` | Test code and test helpers. | always `true` |
| 4 | `config` | Build, CI, package manager and tool settings. | the agent's call |
| 5 | `generated` | Lockfiles, snapshots, recorded fixtures, generated code, vendored code: files a reviewer only skims. | always `true` |

Each section has a title, a short explanation of what changed and why, and the files it owns. The Guide also has an overview, risk notes and a suggested reading order.

## Code

All of it is in `Sources/LinUIAgent/Guide`, Foundation-only and tested on Linux:

| File | What it is |
| --- | --- |
| `Guide.swift` | The Swift model: `Guide`, `GuideSection`, `GuideSectionKind`, `GuideFileRef`, `GuideHunkRef`, `GuideRisk`. Codable, for a later cache. |
| `GuideSchema.swift` | The JSON Schema sent as `AgentPrompt.outputSchema`, and the text limits. |
| `GuidePrompt.swift` | The instructions and the context LinUI sends. |
| `GuideFileClassifier.swift` | Path rules for low-signal files, tests and config. |
| `GuideValidator.swift`, `GuideProblem.swift` | The checks that turn the agent's JSON into a `Guide` or reject it. |
| `GuideGenerator.swift` | Runs the prompt through an `AgentBackend` and returns `.agentOff`, `.ready(Guide)` or `.failed`. |
| `GuideChunking.swift` | Splits a large pull request into parts (`GuideChunking`) and merges the parts' Guides (`GuideMerger`). |
| `GuideProgress.swift` | `GuideProgress`, and `GuideReplyWatcher`, which reads the streamed reply for the section being written. |
| `GuideInput.swift` | What a Guide is made from: the loaded `PullRequestDiff`, the commits and the linked Linear issue. |

`PullRequestDiffClient.commits(_:)` in GitHubAPI loads the commits (`GET /repos/{owner}/{repo}/pulls/{n}/commits`, 100 per page; GitHub lists at most 250). The Review tab loads them only when it asks the agent for a Guide.

## The JSON the agent writes

```json
{
  "overview": "Replaces last-writer-wins conflict resolution with vector clocks, so offline edits merge.",
  "sections": [
    {
      "id": "vector-clocks",
      "kind": "core",
      "title": "Vector clocks decide which edit wins",
      "explanation": "ConflictResolver compares per-device vector clocks …",
      "collapsedByDefault": false,
      "files": [
        { "path": "Sources/Sync/VectorClock.swift" },
        { "path": "Sources/Sync/ConflictResolver.swift", "hunks": [0, 1] }
      ]
    }
  ],
  "risks": [
    { "note": "maxRetries goes from 3 to 5 …", "refs": [{ "path": "Sources/Sync/ConflictResolver.swift", "hunk": 1 }] }
  ],
  "readingOrder": ["vector-clocks"]
}
```

| Field | Type | Notes |
| --- | --- | --- |
| `overview` | string, required | Two to four sentences. Clipped to 1,200 characters. |
| `sections` | array, at least one | |
| `sections[].id` | string, required | A unique slug (`^[a-z0-9][a-z0-9-]*$`, 64 characters at most). |
| `sections[].kind` | enum, required | `core`, `supporting`, `tests`, `config`, `generated`. |
| `sections[].title` | string, required | Says what the group does. Clipped to 120 characters. |
| `sections[].explanation` | string, required | What changed and why. Clipped to 1,500 characters. |
| `sections[].collapsedByDefault` | boolean, required | LinUI overrides it for `core`, `tests` and `generated` (table above). |
| `sections[].files` | array, at least one | |
| `sections[].files[].path` | string, required | Exactly as in the diff. |
| `sections[].files[].hunks` | array of integers, optional | `PatchHunk.id`s (0-based position in the file's patch) worth reading, in reading order. Omitted means the whole file. |
| `risks` | array, required (may be empty) | At most 8; extra ones are dropped. |
| `risks[].note` | string, required | Clipped to 600 characters. |
| `risks[].refs` | array, optional | `{ "path", "hunk"? }`. |
| `readingOrder` | array of section ids, required | |

A section owns its files whole. `hunks` only says where to look first, so a file is never split across sections. In the Swift model each hunk ref carries the hunk's id, its `@@` header and its old and new line ranges, copied from the diff.

`GuideSchema.version` (now 1) is stored in each `Guide`. Bump it when the shape changes, so cached Guides are made again.

## The checks

`GuideValidator` collects every problem in a reply, not only the first. Any problem rejects the whole reply: there is no partial Guide.

- Required fields are present and of the right type. `kind` is one of the five kinds.
- Section ids are unique.
- Every `path` is a changed file of the diff the Guide is for, and every hunk id exists in that file. This applies to risk refs too.
- Every changed file is in exactly one section.
- Files `GuideFileClassifier` classifies must be in their kind: low-signal files in `generated`, tests in `tests`.
- `readingOrder` names only real sections, each once.

What it accepts, it normalizes. It trims and clips text, and sorts sections by kind (keeping the agent's order within a kind). It forces `collapsedByDefault` for core, tests and generated, and appends sections missing from `readingOrder` in kind order.

### Classifier rules

Path rules only, and conservative, because a classified file in the wrong section rejects the Guide. They are checked in this order:

1. **Low-signal** (`generated`): lockfiles by name (`Package.resolved`, `package-lock.json`, `yarn.lock`, `pnpm-lock.yaml`, `bun.lock`, `Cargo.lock`, `Gemfile.lock`, `go.sum`, `poetry.lock`, `uv.lock` and others, plus any `*.lock`), `project.pbxproj`, anything under `Generated/`, `generated/`, `__generated__/`, `node_modules/`, `vendor/`, `third_party/`, `Pods/`, `Carthage/`, `__snapshots__/`, `__Snapshots__/`, generated suffixes (`.generated.swift`, `.pb.go`, `.pb.swift`, `_pb2.py`, `.g.dart`, `.min.js`, `.snap` and similar), and data files (`.json`, `.yaml`, `.txt`, …) under `Fixtures/`, `fixtures/`, `testdata/` or recordings folders.
2. **Tests** (`tests`): anything under `Tests/`, `tests/`, `test/`, `__tests__/`, `spec/` and similar, and names like `*Tests.swift`, `*.test.ts`, `*.spec.js`, `*_test.go`, `test_*.py`. Suffixes match case-sensitively, so `Contest.swift` isn't a test.
3. **Config** (a hint only): dotfiles, `.github/` and other CI folders, `Package.swift`, `package.json`, `tsconfig.json`, `Dockerfile`, `Makefile`, `Info.plist`, `.toml`, `.yml`, `.plist`, `.xcconfig` and similar.

The prompt tells the agent about these: a classified file's context has `mustBeIn` (low-signal, tests) or `suggestedKind` (config).

## The prompt

`GuidePrompt.instructions` is the full instruction text. The context items are:

1. **Pull request**: repository, number, title, description (first 4,000 characters), base and head branch, line counts, file count.
2. **Linked Linear issue**, when there is one: identifier, title, description (first 3,000 characters).
3. **Commits**, when loaded: up to 100, short SHA and message (first 600 characters each).
4. **Changed files**, then one item per file: a JSON line with `path`, `status`, `previousPath`, `additions`, `deletions`, `hunks` (`id` and header), `mustBeIn` or `suggestedKind`, and a `note` for files without a text diff, followed by the patch in a fence. A patch is cut at a line end after 12,000 characters (`patchClipped`), and a prompt carries at most 160,000 characters of patch. Later files get their hunk headers only (`patchOmitted`). Low-signal files never send their patch.

Nothing else goes out: no tokens, no review comments, reviews or reviewers, no avatars, no files outside the diff. `GuideInput` has no credential fields, and the generator has no network access of its own. The backend only answers; it can't write to Linear or GitHub (see `AgentBackend`).

## Generating

`GuideGenerator(settings:backend:)`:

1. **Opt-in.** Unless `AgentSettings.isActive` holds (agent on, current `AgentPrivacyNote` acknowledged, a backend this build can run), it returns `.agentOff(reason)` without touching the backend. Reasons: `.disabled`, `.privacyNoteNotAcknowledged`, `.backendUnavailable`, `.noBackend`. Each has a `message` for the Review tab.
2. **Parts.** `GuideChunking.parts` splits a pull request over one prompt's limits (`.standard`: 120 files, or about `GuidePrompt.totalPatchBudget` characters of file context) into parts. Files are ordered source and config first, then tests, then low-signal files, each in diff order, so the first part holds the main code. A pull request that fits is one part in diff order, and its prompt is the same as before.
3. Each part gets its own session and `GuidePrompt.prompt(for:files:part:)`, which says "This is part 3 of 6", asks for those files only and for an overview of the whole pull request. The reply validates against a `GuideDiffIndex` of that part's files.
4. If a reply isn't JSON or fails validation, it sends one follow-up in the same session that lists the problems (`GuidePrompt.correction`) and asks for the whole corrected Guide. If that fails too, the result is `.failed(.invalidGuide(problems))`, for the whole pull request: there is no Guide from some of the parts. Agent errors (not installed, signed out, timed out, cancelled) are `.failed(.agent(AgentError))`.
5. **Merge.** `GuideMerger.merge` joins the parts' Guides: sections of the same kind and title become one (one "Lockfiles" section, not one per part), ids that repeat across parts get `-<part>`, sections are sorted core, supporting, tests, config, generated, and the reading order follows that. The overview is part 1's; risks are taken from the parts in turn, up to `GuideSchema.maxRisks`. `GuideMerger.coverageProblems` then checks the merged Guide like the validator does (every file once, classified files in their kind) and rejects it otherwise.

It reports `GuideProgress` along the way: `.startingAgent`, `.splitting(files:parts:)`, `.waitingForAgent(part:of:attempt:)`, `.writing(part:of:section:)`, `.validating` and `.merging(parts:)`. `.writing` comes from the agent's reply as it streams: `AgentSession.prompt(_:onText:)` passes each ACP `agent_message_chunk` on, and `GuideReplyWatcher` reports the kind of the last `"kind": "…"` it has seen, only when it changes. Sessions that can't stream (the default implementation) skip `.writing`. The Guide schema is unchanged.

The privacy note went to version 2 for guided review, because it now says that diffs and commit messages are sent. Users who acknowledged version 1 see "The privacy note changed" in Settings › Agent, and the agent stays off for triage and Guides until they accept the new note. Version 3 came with review suggestions ([review-suggestions.md](review-suggestions.md)), which also send existing reviews, review comments and CI check results.

## The Guide tab

The review pane (`PullRequestDiffPane`, in the issue's Review tab, the Reviews pane and pull request windows) has **Guide** and **Diff** tabs and a **Grouped** / **By file** control beside them. Picking an order while on the Guide shows the Diff.

The Guide tab is the grouped story, not a list of links into the file-ordered diff:

- The overview at the top, with risk notes that point at no file or at files in several sections.
- One collapsible group per section, in kind order: title, kind, file count and line counts, then while open the explanation, the section's risk notes ("Watch") and its hunks inline. Each file shows its path, size and Show in Diff, then the hunks the Guide names (all of them when it names none), each as its `@@` header and its rows. A file the Guide only partly shows says how many hunks the Diff tab has besides.
- Core starts open; tests and generated files start collapsed; supporting and config sections follow the agent's `collapsedByDefault`. The chevron opens and collapses a group.
- Clicking a group's title, a hunk's header or a risk note's file link opens the group, scrolls to it and highlights the hunks (the group's, or the one).
- Hunks are the Diff tab's `PatchRowView` rows, cut out of the file's rows with `PatchRow.rows(inHunk:of:)`, so review threads, pending drafts and the comment button work on them as in the Diff.
- The footer has **Regenerate**, where the Guide came from (the sample, or when it was made) and the head commit, and while a Guide is made, the progress line: "Starting the agent…", "Splitting 3,000 files into 25 parts…", "Part 3 of 25 · Core change…", "Merging 25 parts into one guide…".
- A Guide made for an older head commit has a banner over it: "Out of date: this guide is for 1a2b3c4", the loaded head, and **Regenerate** (disabled with the agent off).

The Diff tab's **Grouped** view uses `GuideOutline.diffGroups`: the Guide's sections in the same order with the same files, in the file list and in the diff, each under its section's title. Files pushed after the Guide was made go in a last "Not in the guide" group. Without a Guide, Grouped lists files by path and says why.

### Code

All logic is in LinUIAgent and tested on Linux; the views are in LinUIFeatures.

| Type | What it does |
| --- | --- |
| `GuideOutline` | A Guide laid over the loaded diff: sections with their files' parsed diffs and inline hunks, risks placed on the section they concern, `diffGroups` for the Diff tab, and what a focus highlights and scrolls to. |
| `GuideExpansion`, `GuideFocus` | Which groups are open (from `collapsedByDefault`), and the section or hunk clicked last. |
| `ReviewGuideModel` | The tab's state: `.waitingForDiff`, `.lookingUp`, `.agentOff(reason)`, `.idle`, `.generating(progress)`, `.ready`, `.failed`, plus `isStale` when the Guide shown is for another head. The pane calls `update(diff:settings:autoStart:)` when the diff loads or Settings › Agent changes. |
| `GuideEngine` | `.agent(sharedBackend:)` runs `GuideGenerator` on the backend `AppInbox` already runs for triage and Guide summaries (`AppInbox.sharedAgentBackend(for:)`), and leaves it running. Without one for the current settings it makes one with `AgentBackends.make` and shuts it down after. `.sample()` returns `SampleGuide`. |
| `GuideStore` | `AppInbox.guideStore`, the same `FileGuideStore` as the inbox's one-line summaries, keyed by `GuideCacheKey` (pull request, head SHA, schema version), with `latest(for:)` for the newest Guide at any head. `PullRequestReviewSession` hands it to `ReviewGuideModel`. |
| `SampleGuide` | The sample workspace's Guide for `SamplePullRequest`, the same JSON as `guide-sample-pr.json`, checked by `GuideValidator`. |

### When a Guide is made

- **Stored Guide**: with a store, the model first reads the Guide stored for the head commit (`.lookingUp`). One is there when the Review tab or an inbox row's summary made it for this push, in this run or an earlier one. It shows with "Cached" and the head in the footer, whatever the agent settings: showing it sends nothing.
- **Agent off** (Settings › Agent off, the current privacy note not acknowledged, or a backend this build can't run) and nothing stored: the tab explains why with `GuideAgentOffReason.message`, shows the privacy note, and offers **Turn On Agent…** (or **Review Privacy Note…**), the same confirmation and `AgentPreferences.enable` as Settings › Agent, plus Agent Settings… and Show Diff. No backend is made and nothing is sent. A Guide already made stays on screen; Regenerate is disabled.
- **Agent on, nothing stored**: the Guide is made once per head commit while the Guide tab or the Grouped diff is on screen, with the commits from `PullRequestDiffClient.commits` (none if they fail to load) and the linked issue. The tab shows the progress, and Show Diff Meanwhile. A valid Guide is saved to the store under the head it was made from, so reopening the issue, the inbox row's one-line summary and a restarted LinUI use it without asking again. A failure is shown with Try Again and isn't retried on its own.
- **New commits.** When the loaded head differs from the Guide's (a push while the pane is open, or only an older head's Guide is stored), the Guide stays readable but is marked out of date with the commit it was made for, and files it doesn't know are listed as "Not in the guide". It isn't replaced on its own: swapping the groups while someone reads them is worse than one click, and the agent isn't asked for every push of a pull request nobody reopens. **Regenerate** makes the Guide for the new head and stores it under that head. With the agent off an out-of-date Guide is still shown, and Regenerate is disabled. A push that lands while the first Guide is still being made, with nothing on screen yet, moves on to the new head's Guide by itself (the finished one is stored under its own head).
- **Regenerate** asks again for the loaded head. The Guide on screen and the stored one are replaced only by a valid new Guide; when it fails, the footer says why and the previous Guide stays, on screen and in the store.
- **Sample workspace**: `SampleGuide`, whatever the agent settings. Nothing leaves the Mac, and nothing is read from or saved to the store.

"Open guided review in Linear" stays in the pane's bar as a secondary action.

## One line on inbox rows

PAS-3078. An inbox row about a pull request shows one line from that pull request's Guide under its title: `Guide.oneLineSummary`, the overview's first sentence on one line, clipped at a word to 160 characters. It never shows the sections, risks or hunks, and it doesn't change the triage suggestion or its actions.

| File | What it is |
| --- | --- |
| `GuideSummary.swift` | `GuideSummary.oneLine`, the overview's first sentence. |
| `GuideStore.swift` | `GuideCacheKey` (pull request, head SHA, schema version), `InMemoryGuideStore`, `FileGuideStore`. |
| `PullRequestGuideSource.swift` | `GitHubGuideSource` (head commit and Guide input from GitHub) and `PullRequestRef(inboxItem:issue:)`. |
| `GuideSummaryCoordinator.swift` | Runs after every poll and keeps the line per row. |

Which rows: a row whose URL is a GitHub pull request, or whose issue's cached detail links one (the first, as for triage's Open PR). Linear's `PullRequestNotification` only has an opaque `pullRequestId` ([api-findings.md](api-findings.md)), so a review-request row without an issue gets no line.

After every poll, `GuideSummaryCoordinator`:

1. Does nothing, and shows no line, unless `GuideGenerator.isAgentOn`: the same opt-in and privacy note as triage. It needs a GitHub account too. Without one the head check throws and rows stay as they are.
2. Asks GitHub for each pull request's head (`GET /pulls/{n}`), at most once per 10 minutes per pull request.
3. Reads the Guide stored for that head. If one is stored, it shows the line and makes no agent call.
4. On a miss, for an unread row only and at most two per poll (newest rows first), it loads the diff and commits, runs `GuideGenerator` once for that head and stores a valid Guide under it. A failed generation isn't retried for the same head until LinUI restarts. Read rows only show stored Guides.
5. When the head has no Guide yet (a new push, a failure), the row shows nothing. It never shows an old head's Guide as current. If GitHub can't be reached, the row keeps its line.

Failures are quiet: no banner, no per-row error. Settings › Agent changes reach it through `AppInbox`, which gives triage, Guide summaries and the Review tab's Guide the same backend. `FileGuideStore` writes one JSON file per Guide to `Caches/<bundle id>/Guides`, which sign-out deletes with the rest of the account's local data. The Review tab reads and writes the same store (PAS-3079), so a Guide made there gives the row its line at the next poll, and one made for a row shows in the Review tab. The sample workspace has no Guide summaries.

Tests: `GuideSummaryTests.swift`, with the pmdroid/linui#7 fixtures and `inbox-pr7.json` (an issue row on PAS-3036, which links #7, a `PullRequestNotification` and a plain issue row).

## Fixtures

In `Tests/LinUIAgentTests/Fixtures`:

- `guide-sample-pr.json`: a Guide for `SamplePullRequest` (60 files) with ARC-482.
- `guide-invalid.json`: a rejected payload with a dangling hunk, an unknown file, an unknown kind, a file in two sections, a fixture in core, and an unknown reading-order id.
- `github-pr7-pull.json`, `github-pr7-files.json`: pmdroid/linui#7 recorded from GitHub. Patches are trimmed to the first lines of each hunk. It has a TypeScript server, a Swift client, tests in both languages, CI and package config, and `relay/bun.lock`. Its commits are `Tests/GitHubAPITests/Fixtures/pull-commits.json`.
- `guide-pr7.json`: a Guide for it.
- `inbox-pr7.json`: an inbox page whose first row is on an issue linked to #7, for the inbox line.
