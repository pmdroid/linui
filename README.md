# LinUI

LinUI is a native macOS client for [Linear](https://linear.app). It sorts your inbox into one list per project, opens the full issue, and reviews the linked GitHub pull request from the same window.

Sign-in uses OAuth 2.0 with PKCE. The review pane is built on GitHub's API, because Linear's review UI has no public diff or review API. macOS is the first target. The SwiftUI feature module stays free of AppKit so an iOS target can be added later.

This repository is the project skeleton. The inbox is polled on a schedule (see Inbox polling). Interactive sign-in and review submission arrive as later issues.

![CI](https://github.com/pmdroid/linui/actions/workflows/ci.yml/badge.svg)

## Requirements

- macOS 14 or later to run the app
- Xcode 16 or later (Swift 6) on a Mac
- [mise](https://mise.jdx.dev) for SwiftLint, SwiftFormat, and the Linux Swift toolchain

Linux and CI hosts compile the library modules. The SwiftUI app target is part of the package only when the manifest is evaluated on macOS, because that build needs the macOS SDK. `mise.toml` pins Swift 6.4.3 for Linux. On a Mac, mise leaves Swift to Xcode so the app links the Xcode SDK.

A Linux host also needs a C++ compiler (`g++` on Ubuntu) so the PKCE dependency, swift-crypto, can build.

## Setup

```sh
mise install
```

On a Mac, select an Xcode that includes Swift 6 before building:

```sh
sudo xcode-select -s /Applications/Xcode.app
```

OAuth client IDs are placeholders. Copy `Config/oauth.example.json` if you want a local file, and keep real IDs out of git. `Config/oauth.json` is ignored. The checked-in example and `OAuthClientConfig.placeholder` use `YOUR_LINEAR_CLIENT_ID` and `YOUR_GITHUB_CLIENT_ID`.

## Tasks

| Task | Command | What it does |
| --- | --- | --- |
| Build | `mise run build` | Builds the Swift package. On macOS, also writes `build/LinUI.app`. |
| Test | `mise run test` | Runs the Swift Testing suite. |
| Lint | `mise run lint` | Runs SwiftLint in strict mode. |
| Format | `mise run format` | Rewrites Swift sources with SwiftFormat. |
| Format check | `mise run format-check` | Fails when sources differ from SwiftFormat. |

Open `Package.swift` in Xcode and run the **LinUI** scheme, or on macOS run `mise run build` and open `build/LinUI.app`. Without a saved sign-in the app opens on the welcome screen. **Browse the sample workspace** opens a placeholder three-pane inbox filled with the fictional Northwind workspace.

## Tokens

`TokenStore` (in `LinearAPI`) owns the Linear OAuth tokens:

- The access token, refresh token, and expiry are one generic-password item in the data protection keychain (service `com.pmdroid.linui.linear-oauth`), rewritten in one call after each refresh. A relaunch reads it and skips sign-in.
- A token within 5 minutes of expiry is refreshed before the request goes out. A 401 triggers one refresh and one retry. Concurrent requests share one refresh.
- A refresh whose response is lost (network error, 429, 5xx) is retried with the same refresh token. Linear returns the same new pair for 30 minutes after rotation.
- When Linear refuses the refresh token (`invalid_grant`, after 30 days or a revoke), the item is deleted and the app returns to the welcome screen.
- **Sign Out** (app menu, or Settings → Accounts) posts the refresh token to `https://api.linear.app/oauth/revoke`, which revokes the whole grant, then deletes the item. Offline, the item is still deleted and the welcome screen says the revoke did not reach Linear.
- Sign-out (and a refused refresh token) also deletes cached account data listed in `LocalAccountData`: the app's Caches folder, `Application Support/com.pmdroid.linui/Account`, and `UserDefaults` keys that start with `account.` (plus a few named keys). Features that cache account data must write there. Preferences such as poll intervals stay.

Tokens are not written to `UserDefaults`, logs, or files. HTTP goes through an ephemeral `URLSession` with no URL cache, and `OAuthTokens` prints and dumps without its token values.

The data protection keychain needs a code-signed app with a team ID. An unsigned or ad-hoc build gets `errSecMissingEntitlement` (-34018) and stays on the welcome screen.

## Settings

**LinUI → Settings…** (⌘,) has two tabs. Choices are stored in `UserDefaults` and persist across launches.

- **General**: poll intervals (see Inbox polling) and **Mark notifications as read when opened** (`inbox.autoMarkReadOnOpen`, on by default). The inbox applies it when opening a row once the read/unread actions are in.
- **Accounts**: the signed-in Linear user, email and workspace, loaded with the `viewer` query by `LinearViewerClient`, and **Sign Out…**, which asks for confirmation and then signs out as described above. A GitHub section is a placeholder until GitHub sign-in lands.

## Project structure

```
Package.swift                 Swift package: libraries, tests, and the macOS app
Sources/LinUICore             Inbox models, bucket grouping, sample workspace, poll scheduler
Sources/LinearAPI             OAuth + PKCE, token store and Keychain item, inbox client, rate-limit headers, GraphQL decoders
Sources/GitHubAPI             Pull request loading, patch parser, review threads, diff rows, sample PR
Sources/LinUIFeatures         SwiftUI welcome screen, sidebar, notification list, issue detail, Settings
Sources/LinUI                 macOS app entry point
App/Info.plist                Bundle metadata for LinUI.app
Config/oauth.example.json     Placeholder OAuth client IDs
Scripts/build.sh              Package build and macOS app bundle
Scripts/subscription-probe.ts Bun probe for Linear's websocket subscriptions (person-run, needs a token)
docs/                         API spike results
Tests                         Swift Testing suites for models, decoders, PKCE, tokens, and polling
```

`LinUICore`, `LinearAPI`, and `GitHubAPI` depend only on Foundation (and swift-crypto for the PKCE hash). The Keychain item is compiled only where the Security framework exists. They build and test without a GUI. `LinUIFeatures` is the shared SwiftUI layer. An iOS app can depend on it later and add its own entry point next to `Sources/LinUI`.

Inbox rows are grouped client-side:

- an issue goes to its project, or to **No project**
- a project update goes to that project
- a pull-request notification goes to **Reviews**
- document, initiative, system, and unknown rows go to **Other**

## Inbox polling

Linear has no webhook for a user's inbox, so `PollScheduler` (in `LinUICore`) polls the first page of `inboxNotifications`. Each poll is one request. Signed in, `LinearInboxClient` sends it through `AuthorizedTransport`, so it gets the same token refresh as every other API call. The sample workspace polls the bundled Northwind rows.

| When | Next poll |
| --- | --- |
| App active | every 60 s (about 60 requests an hour; the OAuth limit is 5,000) |
| App inactive or window hidden | every 5 min |
| App becomes active, **Refresh Inbox** (⌘R), or a mutation calls `refreshNow()` | at once, but at least 5 s after the previous request |
| HTTP 429 or a `RATELIMITED` GraphQL error | the longest of `Retry-After`, the budget reset time, and an exponential backoff of 60 s doubling to 30 min |
| A successful response says a budget is spent | the `X-RateLimit-*-Reset` time |

Change both intervals under **Settings → General → Check the inbox every**. Anything below 30 s counts as 30 s. `LinearInboxClient` reads `X-RateLimit-Requests-*`, `X-RateLimit-Complexity-*`, and `X-Complexity` on every response. The scheduler diffs each successful poll against the previous rows. `InboxDiff.newUnread` lists the rows a local notification should announce later. It stays empty on the first load. The sidebar footer shows "Synced 12s ago", or the retry time while rate limited.

The scheduler takes a `PollClock`. Tests use a manual clock, so the backoff and hourly request count are checked without waiting.

Linear's schema also has `notificationCreated` / `notificationUpdated` / `notificationArchived` subscriptions over `wss://api.linear.app/graphql`. They are undocumented and unverified with an OAuth token, so LinUI does not use them. [docs/realtime-subscriptions.md](docs/realtime-subscriptions.md) has the evidence, the probe script to run with a real token, and the question for Linear.

## Replies

A comment or mention notification has a reply box under the notified comment, and every comment thread in the issue's activity has one at its end. Type Markdown and press ⌘↩, or click **Send**. `LinearCommentClient` sends `commentCreate(input: { id, issueId, parentId, body })`.

- `parentId` is always the thread's top-level comment. Linear's web app nests replies one level deep, so a reply to a reply goes under the same top-level comment. The inbox query asks for the notified comment's `id` and `parent { id }` to find it.
- The reply appears in the thread as soon as you send it, marked "Sending…". The client picks the comment's UUID, so the row keeps its ID when Linear confirms it.
- If the send fails, the row is removed, the text goes back into the box, and the error shows under it. Text typed while it was sending is kept after the restored reply.
- `ReplyComposer` keeps drafts per thread for the life of the window, so switching notifications and coming back leaves a half-written reply in place.

## Pull request diff

An issue with a linked GitHub pull request lists it under **Pull requests** in the detail pane. **Review changes** opens the pull request in its own window. The pane is read-only. Submitting reviews is PAS-3032.

- **Resolving the PR.** Linear stores a linked PR as an attachment with the URL `https://github.com/{owner}/{repo}/pull/{number}`. `PullRequestURLParser.pullRequests(in:)` turns the issue's attachment URLs into `PullRequestRef`s.
- **Loading.** `PullRequestDiffClient` reads `GET /repos/{o}/{r}/pulls/{n}` first, so a missing or forbidden repository fails after one request. Then it loads `/files`, `/comments` (inline review comments) and `/reviews` in parallel, 100 per page, following `Link: rel="next"` up to GitHub's 3,000-file cap. Requests use an ephemeral `URLSession` with no cache.
- **Parsing.** `PatchParser` turns each file's `patch` into hunks with base and head line numbers. It handles `\ No newline at end of file`, CRLF line endings and missing hunk counts. A file without a patch is shown as renamed without changes, binary or empty, or too large for the API, based on its status and line counts.
- **Threads.** Replies are grouped under their first comment. A thread is placed under the line its `side` (`LEFT` = base, `RIGHT` = head) and `line` point to, in both layouts. Whole-file comments and comments on lines the patch doesn't show sit at the top of the file. Outdated comments (`line: null`) sit behind a disclosure at the end of the file.
- **Layout.** Choose **Unified** or **Split** in the toolbar. The choice is remembered. In split view, each run of deletions is paired line by line with the additions that follow it.
- **Big pull requests.** Patches are parsed and laid out off the main thread. The diff is one lazy stack where every line and thread is its own row, and the file list is a `List`, so only the rows on screen are built. A test builds 3,000 files of 120 lines each.
- **Viewed.** The checkbox next to each file is stored on this Mac (`UserDefaults`, keys `account.github.viewedFiles.*`, cleared on sign-out). It is keyed by the file's blob SHA, so a file that changes after you viewed it is unchecked again, as on GitHub. Viewed files collapse to their header.
- **Errors.** 404, and 403 without a rate limit, mean the token can't read the repository, and the pane explains what access the GitHub App needs. A 401 asks you to connect GitHub again. A 403 with `X-GitHub-SSO` offers the SAML authorization link. A rate limit shows when to retry.
- **Open in Linear.** Opens the issue in Linear for features that only Linear has, such as Guided Reviews. **Open on GitHub** opens the pull request.

GitHub sign-in (PAS-3028) isn't in the app yet. Until it is, public repositories load anonymously (60 requests an hour; one pull request takes 4 or more), and `LINUI_GITHUB_TOKEN` in the run scheme's environment supplies a token for private ones. In the sample workspace, ARC-482 links the fictional `northwind/atlas-sync#1287`, which loads from `SamplePullRequest` without network: 59 files, including a rename, a binary file and a patch too large for the API, plus review threads on both sides.

## Continuous integration

GitHub Actions runs on `macos-26` with Xcode 26.6. The workflow installs SwiftLint and SwiftFormat through mise, then runs `lint`, `format-check`, `build`, and `test`.

## License

MIT. See [LICENSE](LICENSE).
