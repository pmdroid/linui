# LinUI

LinUI is a native macOS, iPhone and iPad client for [Linear](https://linear.app). It sorts your inbox into one list per project, opens the full issue, and reviews the linked GitHub pull request from the same window.

Sign-in uses OAuth 2.0 with PKCE. The review pane is built on GitHub's API, because Linear's review UI has no public diff or review API. macOS is the first target. The iOS app shares the SwiftUI feature module and the app entry point (see iPhone and iPad).

This repository is the project skeleton. The inbox is polled on a schedule (see Inbox polling), and `LinearGraphQL` is a typed GraphQL client generated from Linear's schema. Reviews are submitted to GitHub from the pull request pane (see Submitting reviews).

![CI](https://github.com/pmdroid/linui/actions/workflows/ci.yml/badge.svg)

## Requirements

- macOS 14 or later to run the Mac app, iOS 17 or later for iPhone and iPad
- Xcode 16.3 or later (Swift 6.1) on a Mac. Apollo iOS 2.5 needs Swift tools 6.1.
- [mise](https://mise.jdx.dev) for SwiftLint, SwiftFormat, and the Linux Swift toolchain

Linux and CI hosts compile the library modules. The SwiftUI app target and the Apollo GraphQL client (`LinearGraphQL`) are part of the package only when the manifest is evaluated on macOS. The app needs the macOS SDK, and Apollo iOS does not build on Linux (see [GraphQL client](#graphql-client)). `mise.toml` pins Swift 6.4.3 for Linux. On a Mac, mise leaves Swift to Xcode so the app links the Xcode SDK.

A Linux host also needs a C++ compiler (`g++` on Ubuntu) so the PKCE dependency, swift-crypto, can build.

## Setup

```sh
mise install
```

On a Mac, select an Xcode that includes Swift 6 before building:

```sh
sudo xcode-select -s /Applications/Xcode.app
```

The LinUI OAuth app's Linear client ID, `dee6ce5b011df551f3e6fec5a669654c`, is in `LinearOAuthApp.clientID` (`Sources/LinearAPI/OAuth.swift`). Client IDs are public. Sign-in uses PKCE, and Linear exchanges a PKCE code without the client secret, so the secret stays in Linear's settings and is never in the repo or the app. The GitHub client ID is still a placeholder.

Without other configuration the app signs in with `OAuthClientConfig.bundled`: the LinUI client ID and the development redirect `http://localhost:8787/oauth/callback`. To point a local build at your own OAuth apps, copy `Config/oauth.example.json` to `Config/oauth.json`, which git ignores, and fill in your IDs. On macOS, `mise run build` copies it into `LinUI.app`, and it then replaces the bundled config. The example and `OAuthClientConfig.placeholder` use `YOUR_LINEAR_CLIENT_ID` and `YOUR_GITHUB_CLIENT_ID`.

## Signing in

The welcome screen's **Sign in with Linear** button starts an OAuth 2.0 authorization code sign-in with PKCE. There is no API key option.

1. `LinearAuthorization` makes a fresh 32-byte `code_verifier`, its S256 `code_challenge` and a random 32-byte `state`. It opens `https://linear.app/oauth/authorize` with `client_id`, `redirect_uri`, `response_type=code`, `scope=read,write`, `state`, `code_challenge`, `code_challenge_method=S256` and `actor=user`. The verifier never leaves the app before step 4.
2. SwiftUI's `WebAuthenticationSession` (`ASWebAuthenticationSession`) shows the page. How the reply gets back depends on the redirect URI:
   - **https** (release): on macOS 14.4 and iOS 17.4 the session captures the redirect itself with `ASWebAuthenticationSession.Callback.https(host:path:)`, which needs the associated domain below. Earlier systems wait for `com.pmdroid.linui://oauth/callback`. If the page loads anyway, `Site/linear/callback.js` forwards there, and the app's `onOpenURL` hands the URL to the sign-in in progress.
   - **http://localhost** (development, the current `OAuthClientConfig.bundled`): `LoopbackRedirectServer` listens on `127.0.0.1` and `::1`, port 8787, for the length of the sign-in. It answers `GET /oauth/callback` with a 302 to `com.pmdroid.linui://oauth/callback`, passing on only `code`, `state`, `error` and `error_description`. The session captures that URL. If another app holds the port, the welcome screen says so before the browser opens.
3. The reply's `state` is compared with the one sent before anything else in it is used. A reply with a different or missing `state` is dropped, and nothing is sent to Linear. `error=access_denied`, other OAuth errors, a closed window and a busy port each show their own line on the welcome screen (`LinearSignInError`).
4. `OAuthTokenClient.exchange` posts the code as a form to `https://api.linear.app/oauth/token`: `grant_type=authorization_code`, `code`, `redirect_uri`, `client_id` and `code_verifier`. No client secret is sent.
5. `LinearWorkspaceGrants` asks Linear's `viewer` with the new access token which workspace the grant is for, and saves the tokens in that workspace's own `TokenStore` and Keychain item. The app switches to that workspace's inbox. A grant whose workspace can't be loaded is revoked and the sign-in fails.

`LinearSignInFlow` runs these steps, and `Tests/LinearAPITests/SignInTests.swift` and `SignInFlowTests.swift` cover them, including the localhost redirect over a real socket.

## Sign-in callback

Linear accepts only absolute http(s) redirect URIs, so a custom scheme such as `com.pmdroid.linui://` cannot be registered. The LinUI OAuth app in Linear (Settings → API → OAuth applications, grant type `authorization_code`) lists exactly these two redirect URIs:

| Build | Redirect URI | Defined in |
| --- | --- | --- |
| Release | `https://linui.example.com/linear/callback` | `LinearRedirect.production` |
| Development | `http://localhost:8787/oauth/callback` | `LinearRedirect.development` |

Linear compares the `redirect_uri` the app sends with this list character for character. `CallbackSiteTests` check that the configs send these values.

For now every build uses the development URI (`OAuthClientConfig.bundled` is `.development`). The release host is still the placeholder `linui.example.com`, and `Site/` is not deployed yet. Once a real host serves `Site/`, follow "Changing the callback domain" below.

`Site/` is the static site served on the callback host:

- `linear/callback.html` is the release redirect target. On macOS 14.4 and later, `ASWebAuthenticationSession` captures the https redirect before the page loads. If the page does load (for example in an external browser), `callback.js` forwards `code`, `state`, `error`, and `error_description` to `com.pmdroid.linui://oauth/callback`, the URL scheme registered in `App/Info.plist` and `iOS/Info.plist`. It also removes the code from the address bar.
- `.well-known/apple-app-site-association` lists `W363QN58YY.com.pmdroid.linui` (Team ID plus bundle ID) under `webcredentials`. This proves to macOS that the app may receive https callbacks for the host. `App/LinUI.entitlements` holds the matching `webcredentials:<host>` associated domain. Associated domains need a build signed with a provisioning profile for that team that allows them. `Scripts/codesign-app.sh` leaves the associated domain out when the profile doesn't (see Keychain), so local builds return through the development URI.
- `_headers` makes Cloudflare Pages and Netlify serve the association file as `application/json`.

Host `Site/` on Cloudflare Pages or Netlify: connect the repository, leave the build command empty, set the output directory to `Site`, and add the callback host as a custom domain. GitHub Pages does not work here. It serves files without an extension, such as the association file, as `application/octet-stream`, and it cannot set response headers.

After a deploy, check the live site against `Site/`:

```sh
mise run site-check
```

The script fails when the association file redirects, is not served as `application/json`, or differs from the repository copy. Apple's CDN can take up to a day to fetch a changed association file. The script reports a stale CDN copy as a note, not a failure.

### Changing the callback domain

1. Add the new host as a custom domain of the site and wait for its certificate.
2. Set `LinearRedirect.callbackHost` in `Sources/LinearAPI/OAuthRedirect.swift`.
3. Change `webcredentials:<host>` in `App/LinUI.entitlements`.
4. Update the release redirect URI in the table above.
5. In Linear, add `https://<new host>/linear/callback` to the OAuth app's redirect URIs. Keep the old URI until every installed build uses the new host, then remove it.
6. Run `mise run test`, deploy, and run `mise run site-check`.
7. Once the site check passes, set `OAuthClientConfig.bundled` to `.production`. A local build that isn't signed for the team can keep the localhost URI by setting `linearRedirectURI` in its `Config/oauth.json`.

To change the Apple team or bundle ID, update `AppIdentity` in the same Swift file, `App/Info.plist`, and the app ID in `Site/.well-known/apple-app-site-association`. The tests fail until all three agree.

## Tasks

| Task | Command | What it does |
| --- | --- | --- |
| Build | `mise run build` | Builds the Swift package. On macOS, also writes `build/LinUI.app`, signed with your Apple Development identity and profile when it finds them, otherwise ad hoc with a warning (see Keychain). |
| Build iOS | `mise run build-ios` | macOS only. Generates `iOS/LinUI.xcodeproj` and builds the iPhone/iPad app for the simulator. |
| Test | `mise run test` | Runs the Swift Testing suite. |
| Lint | `mise run lint` | Runs SwiftLint in strict mode. |
| Format | `mise run format` | Rewrites Swift sources with SwiftFormat. |
| Format check | `mise run format-check` | Fails when sources differ from SwiftFormat. |
| Codegen | `mise run codegen` | Downloads the pinned Linear schema and regenerates `Sources/LinearGraphQL/Generated`. |
| Site check | `mise run site-check` | Compares the deployed callback site with `Site/`. |

Open `Package.swift` in Xcode and run the **LinUI** scheme, or on macOS run `mise run build` and open `build/LinUI.app`. Without a saved sign-in the app opens on the welcome screen. **Browse the sample workspace** opens a three-pane inbox filled with the fictional Northwind workspace. Its issues load after a short fake delay, so the loading and cached paths are visible.

## Workspaces

LinUI can be signed in to several Linear workspaces at once and shows one at a time.

- **Switching.** The sidebar header names the shown workspace and opens a menu of every signed-in workspace, the sample workspace, **Add Linear Workspace…** and **Manage Accounts…**. Choosing a workspace stops the poller and starts one with that workspace's token store, offline cache and inbox controller, so the inbox, projects, issue detail, replies and triage only ever see that workspace's rows. The last shown workspace is shown again at the next launch.
- **Adding.** **Add Linear Workspace…** (header menu, or Settings › Accounts) runs the same OAuth sign-in. Linear's authorize page chooses the workspace. Signing in to a workspace that is already signed in replaces only its tokens.
- **Signing out.** Settings › Accounts signs out of one workspace (**Sign Out…** on its row) or all of them. Signing out of one revokes its grant, deletes its Keychain entry and its cached inbox, and leaves the others signed in. Signing out of the last one, or **Sign Out of All…**, is the full sign-out below and returns to the welcome screen.
- **Per-workspace settings.** Inbox rules, agent settings and learned mute suggestions belong to the Linear user of each workspace. Switching stashes the shown user's copy (`account.<key>.<user id>` in `UserDefaults`) and brings back the other's (`AccountStash`).
- **Sample workspace.** **Browse the sample workspace** is a separate mode without tokens. It is in the header menu too, and browsing it leaves the signed-in workspaces signed in.
- **Model.** `LinearWorkspaces` (in `LinearAPI`, tested on Linux) holds the list, the selection and each workspace's store and cache; `AuthSession` (in `LinUIFeatures`) maps it to the screens. `Tests/LinearAPITests/LinearWorkspacesTests.swift` covers two grants, switching, the legacy migration and sign-out of one vs all. `FinearWorkspacesTests` signs in to both of finear's fixture organizations through its consent page when `LINUI_FINEAR_URL` is set.

## Tokens

`TokenStore` (in `LinearAPI`) owns one workspace's Linear OAuth tokens. `LinearWorkspaceGrants` keeps one per signed-in workspace:

- The access token, refresh token, and expiry are one entry (service `com.pmdroid.linui.linear-oauth`, account = the workspace id) in the combined sign-in item, rewritten after each refresh. A relaunch reads the item once and skips sign-in. Where it lives is described under Keychain below.
- Builds before multi-workspace sign-in kept their one grant under account `linear`. On the first launch after the upgrade the app asks Linear which workspace it belongs to, writes it under that workspace's id and deletes the `linear` item. Offline, the grant keeps working from the old item until the move succeeds.
- Refresh, revoke and expiry of one workspace's tokens never touch another workspace's item.
- A token within 5 minutes of expiry is refreshed before the request goes out. A 401 triggers one refresh and one retry. Concurrent requests share one refresh.
- A refresh whose response is lost (network error, 429, 5xx) is retried with the same refresh token. Linear returns the same new pair for 30 minutes after rotation.
- When the Keychain refuses to save a refreshed pair, Linear has already rotated the refresh token, so the store keeps the new pair in memory and the session keeps working. It doesn't pretend the pair is saved: `TokenStore.saveStatus` turns `.unsaved`, the main window and Settings › Accounts show a warning with **Try Again**, and the store tries the write again on the next request after a minute. A failed save during sign-in fails the sign-in and shows the Keychain error.
- When Linear refuses the refresh token (`invalid_grant`, after 30 days or a revoke), that workspace's item and cache are deleted. The other workspaces stay signed in and Settings › Accounts says which one ended; without another one the app returns to the welcome screen.
- **Sign Out** (app menu, or Settings → Accounts) posts each refresh token to `https://api.linear.app/oauth/revoke`, which revokes the whole grant, then deletes its Keychain entry. Offline, the entry is still deleted and the welcome screen says the revoke did not reach Linear.
- Signing out of every workspace (and a refused refresh token of the last one) also deletes cached account data listed in `LocalAccountData`: the app's Caches folder, `Application Support/com.pmdroid.linui/Account`, and `UserDefaults` keys that start with `account.` (plus a few named keys). Features that cache account data must write there. Preferences such as poll intervals stay.

Tokens are not written to `UserDefaults`, logs, or files. HTTP goes through an ephemeral `URLSession` with no URL cache, and `OAuthTokens` prints and dumps without its token values.

### Keychain

Every sign-in (the Linear tokens of each workspace and the GitHub credential) is in **one** generic-password item, "LinUI sign-ins" (service `com.pmdroid.linui.sign-ins`). `KeychainCredentials` (in `LinearAPI`) reads it once per launch, on the first restore, and keeps it in memory: restoring every workspace and GitHub is one Keychain read, so at most one prompt. Token requests and inbox polls never touch the Keychain. Sign-in, a rotated token and sign-out rewrite the item. `KeychainTokenPersistence` (one entry per workspace id) and `KeychainGitHubCredentialPersistence` are views into it, and the app shares one instance (`KeychainCredentials.system`).

Which keychain it lives in depends on how the build is signed:

- **Data protection keychain** (macOS builds with LinUI's keychain access group, and iOS). It has no per-app access list, so it never asks for the keychain password, after a relaunch or a rebuild. It needs the `keychain-access-groups` entitlement `W363QN58YY.com.pmdroid.linui` (in `App/LinUI.entitlements`), which macOS only honours in a build signed by team `W363QN58YY` with a provisioning profile that allows it. Items are readable after first unlock, on this device only, and show under **Local Items** in Keychain Access.
- **Login keychain** (macOS builds without the access group). The data protection keychain answers `errSecMissingEntitlement` (-34018), and `KeychainItem` falls back to the login keychain (`KeychainLayout.withoutDataProtection`). Its items have an access list tied to the app's code signature:
  - Signed with an Apple Development identity of the team (no profile): every build has the same designated requirement (bundle ID `com.pmdroid.linui` + team `W363QN58YY`). macOS asks once; after **Always Allow** a relaunch or rebuild doesn't ask again.
  - Signed ad hoc (`codesign --sign -`): the only identity is the code hash, which every rebuild changes. The item's partition list ties it to the build that wrote it, so macOS asks again after every `mise run build`. **Always Allow** lasts until the next rebuild.

**Development signing.** `mise run build` calls `Scripts/codesign-app.sh`, which signs `build/LinUI.app` with the best identity it finds:

1. An `Apple Development` identity whose certificate belongs to team `W363QN58YY` (from `security find-identity -v -p codesigning`, checked against the certificate's team, not the ID in its name), plus a macOS App Development provisioning profile for `W363QN58YY.com.pmdroid.linui` that includes that certificate and this Mac. The profile is embedded, and the app is signed with the entitlements from `App/LinUI.entitlements` the profile allows (the associated domain is left out until the App ID has it). Sign-ins use the data protection keychain.
2. The identity without a matching profile: signed without entitlements, since macOS refuses to launch an app whose restricted entitlements no profile allows. Sign-ins use the login keychain, and Always Allow survives rebuilds. The script prints a warning.
3. No identity: signed ad hoc, with a warning that keychain prompts will return after the next rebuild. Sign-in still works.

To set it up:

- **Certificate.** Xcode → Settings → Accounts → select the team → **Manage Certificates…** → **+** → **Apple Development**. Check it with `security find-identity -v -p codesigning`; the build picks it up from then on.
- **Profile.** In the Apple Developer portal, register this Mac (its Provisioning UDID is in System Information → Hardware), make sure the App ID `com.pmdroid.linui` exists, and create a **macOS App Development** profile for it with your certificate and this Mac. Save it as `Config/LinUI.provisionprofile` (git ignores it), or point `LINUI_PROVISIONING_PROFILE` at it. Profiles Xcode downloaded to `~/Library/Developer/Xcode/UserData/Provisioning Profiles` are found too.
- `LINUI_CODESIGN_IDENTITY` (a SHA-1 or name) picks an identity by hand.

**Migration.** Builds before the combined item kept one item per sign-in: per workspace under `com.pmdroid.linui.linear-oauth` (and account `linear` before multi-workspace sign-in), and GitHub under `com.pmdroid.linui.github-oauth` / `github`, in the login keychain (and the data protection keychain before that). The first launch without a combined item reads each of them once, which can ask once per item, and writes the combined item. When the combined item is in the data protection keychain the old items are then deleted; a build without the access group leaves them in the login keychain. An item the user denies is remembered in the combined item and asked for again on the next launch; until then the others still work. After that, a launch reads only the combined item. A login copy of the combined item (from a build without the access group) moves to the data protection keychain on the next entitled launch. A build without the access group can't read sign-ins that are only in the data protection keychain, so it starts signed out.

Keychain errors carry the `OSStatus` and its system message. `SystemKeychainTests` exercises the real keychain when run with `LINUI_KEYCHAIN_TESTS=1`.

## Settings

**LinUI → Settings…** (⌘,) has six tabs (the iPhone and iPad app has all but Agent and Experimental). Choices are stored in `UserDefaults` and persist across launches.

- **General**: **Open LinUI at login** (see Menu bar), **Appearance** (System, Light or Dark; `appearance.preference`, System by default), poll intervals (see Inbox polling) and **Mark notifications as read when opened** (`inbox.autoMarkReadOnOpen`, on by default). Selecting a row then marks it read (see Inbox actions). On macOS, **Developer** turns on debug capture and Missing data badges (`debug.developerMode`, off by default) and sets what debug exports may contain (see [docs/debug-export.md](docs/debug-export.md)).
- **Notifications**: local notifications (see Local notifications).
- **Filters**: the inbox rules (see Inbox rules).
- **Agent** (macOS): the inbox triage agent, off by default (see Triage agent).
- **Experimental** (macOS): **Live windows**, off by default (see Live windows).
- **Accounts**: every signed-in Linear workspace with its user and email, loaded with the `viewer` query by `LinearViewerClient`, **Show** to switch to it and **Sign Out…** for that workspace alone; **Add Workspace…**; and **Sign Out of All…** (see Workspaces and Tokens). Below it, the GitHub section connects GitHub or shows the connected account with its own **Sign Out…** (see GitHub sign-in).

On macOS, **Appearance** sets `NSApp.appearance` (`AppAppearance`, started by the app delegate before the first window draws), so every window follows it: the inbox and welcome window, Settings, pull request windows and the menu bar popover, whose window SwiftUI's `preferredColorScheme` doesn't reach. System clears it, so LinUI follows macOS when it switches. On iOS, `RootView` and the Settings sheet use `preferredColorScheme`. Diff highlighting reads the resulting `colorScheme`.

## GitHub sign-in

The Review tab reads pull requests through GitHub, signed in with a GitHub App user token from the device flow. [docs/github-auth.md](docs/github-auth.md) records why this method was chosen over an OAuth App or a fine-grained PAT, how to set up the GitHub App, and how to check access with `Scripts/github-access-check.sh`.

- GitHub is optional. Without it, the inbox and issues work, and an issue's Review tab (shown when it has linked pull requests) lists them above a **Connect GitHub** prompt, and their diffs show the same prompt.
- `GitHubTokenStore` (in `GitHubAPI`) keeps the token, refresh token, expiry and account as one entry (service `com.pmdroid.linui.github-oauth`) in the same combined Keychain item as the Linear tokens (see Keychain). It refreshes the 8-hour access token before it expires, with no client secret. A refreshed token the Keychain refuses is kept in memory, reported and saved again, as for Linear.
- **Settings › Accounts › GitHub** shows the connected account and **Sign Out…**, which deletes only the GitHub entry.

## Project structure

```
Package.swift                 Swift package: libraries, tests, and the macOS app
Sources/LinUICore             Inbox models, bucket grouping, notification kinds, Markdown, sample workspace, poll scheduler and background refresh policy, optimistic inbox actions, local notification planning, Reviews queue and GitHub poll planner, diff syntax highlighting, offline cache reconcile
Sources/LinearAPI             OAuth + PKCE sign-in flow and localhost redirect listener, token store and Keychain item, inbox client and inbox action mutations, rate-limit headers, GraphQL decoders, pull-request link lookup
Sources/GitHubAPI             GitHub device-flow sign-in and token store, pull request URL parsing and file JSON, review search client, rate-limit headers, diff loading and patch parsing, review drafts and the review submit client
Sources/LinearGraphQL         Apple platforms only: LinearClient on Apollo iOS, plus Generated/ from codegen
Sources/LinUIAgent            AgentBackend protocol for triage and guided-review agents, the Guide model, prompt and validator, the Agent Client Protocol (ACP) client and stdio process transport for Codex, binary lookup, per-account agent settings
Sources/LinUIFeatures         SwiftUI welcome screen, sidebar, notification list, issue detail and Review tab, Reviews list and review pane, inbox action commands, local notifications, menu bar popover (macOS), Settings, highlighted diff rows, inline pull request review and the optional pull request window (loading, patch parser and threads live in GitHubAPI), SwiftData offline cache
Sources/LinUI                 App entry point shared by the macOS executable and the iOS app, plus MacAppSupport.swift (menu bar, Dock), ScreenCaptureBackend.swift, LiveInputSurface.swift, LiveInputPoster.swift and LiveOverlayPanels.swift (Live windows), LinkOpener.swift (clicked links) and IOSAppSupport.swift (background refresh)
App/Info.plist                Bundle metadata for the macOS LinUI.app
App/LinUI.entitlements        Keychain access group and associated domain for the https sign-in callback
iOS/project.yml               XcodeGen spec for the iPhone and iPad app (the .xcodeproj is generated)
iOS/Info.plist                Bundle metadata for the iOS app, including the background refresh task
Config/oauth.example.json     Template for a local Config/oauth.json override
Site                          Static OAuth callback page and apple-app-site-association
GraphQL/Operations            Inbox, IssueDetail and inbox mutation documents for codegen
apollo-codegen-config.json    Apollo iOS codegen settings
Scripts/build.sh              Package build and macOS app bundle
Scripts/codesign-app.sh       Signs LinUI.app with the Apple Development identity and profile, or ad hoc
Scripts/build-ios.sh          Generates the iOS project and builds it for the simulator
Scripts/codegen.sh            Pinned schema download and Apollo codegen
Scripts/codegen-linux         Docker build of apollo-ios-cli for Linux hosts
Scripts/check-callback-site.sh
                              Compares the deployed callback site with Site/
Scripts/github-access-check.sh
                              Checks a GitHub token can read a PR, its files and review comments
Scripts/subscription-probe.ts Bun probe for Linear's websocket subscriptions (person-run, needs a token)
Scripts/api-spike.sh          Runs the Linear operations, inbox mutations and a token refresh live (person-run, see docs/api-findings.md)
docs/                         API findings (api-findings.md), GitHub auth decision (github-auth.md), realtime spike
Tests                         Swift Testing suites for models, decoders, PKCE, tokens, GitHub sign-in, polling, the GraphQL client, and diff highlighting
```

`LinUICore`, `LinUIAgent`, `LinearAPI`, and `GitHubAPI` depend only on Foundation (and swift-crypto for the PKCE hash). `GitHubAPI` reuses the HTTP transport and Keychain item from `LinearAPI`, and the review models from `LinUICore`. The Keychain item logic (`KeychainItem`, migration) is Foundation-only and tested on Linux against a fake backend; `SystemKeychain`, which calls the Security framework, is compiled only where it exists. They build and test without a GUI. `LinUIFeatures` is the shared SwiftUI layer for both platforms. None of the shared modules may import AppKit, UIKit or Cocoa; a SwiftLint rule (`no_platform_ui_framework_in_shared_modules`) fails the build if one does. Platform code goes in `Sources/LinUI` or behind `#if os(...)`.

Inbox rows are grouped client-side by their GraphQL `__typename`. Linear's `category` field is the notification reason (`mentions`, `reviews`, ...), so it picks the row icon but not the bucket:

- an issue goes to its project, or to **No project**
- a project update goes to that project
- document, initiative, system, and unknown rows go to **Other**

**All** lists every row a mute rule doesn't hide. Projects are sorted by their newest notification. Each one shows the project's emoji icon, or a dot in the project color when the icon is one of Linear's named icons. Buckets without rows are hidden, except **Reviews**, which lists GitHub pull requests (below), and **Muted**, which lists what the mute rules hide (see Inbox rules). Each unread badge counts the unread rows in that bucket's list.

Linear pull-request notifications stay in **All**. Their `pullRequestId` is opaque and no public query resolves it, so they can't be matched to a pull request.

## Notification list and message

Each row shows the unread dot, the actor's avatar with a type icon, the issue identifier and title, a one-line summary such as "Maya Chen mentioned you", a one-line snippet of the message, and the relative time. The All/Unread filter is kept per sidebar bucket.

Icons and summaries come from `NotificationEvent` in `LinUICore`. A known `type` uses its own entry. An unknown `type` still renders. It falls back to Linear's `category` (for example `mentions` or `reactions`), then to words in the type string, then to the entity it points at. With nothing recognizable, the row keeps Linear's own words.

Selecting a row shows the full message in the detail pane: the comment, the comment it replies to, the project update, and the reaction emoji. Bodies are rendered from Markdown by the parser in `LinUICore` (issue descriptions and comments use it too), which handles paragraphs, headings, bullet, ordered and task lists, fenced code, quotes, inline code, links, images, emphasis, `@mentions`, and Linear issue and profile URLs.

Keyboard: ↑/↓ move through the list (it has focus when the window opens). Return or a double-click opens the notification in Linear.

## Inbox polling

Linear has no webhook for a user's inbox, so `PollScheduler` (in `LinUICore`) polls `inboxNotifications`. Each poll asks for 50 rows at a time and follows `endCursor` until the last page (`InboxPaginator`), so a poll is one request per 50 notification groups, capped at 100 pages. Rows that repeat across pages are kept once. Signed in, `LinearInboxClient` sends it through `AuthorizedTransport`, so it gets the same token refresh as every other API call. The sample workspace polls the bundled Northwind rows.

| When | Next poll |
| --- | --- |
| App active | every 60 s (about 60 requests an hour per page of 50; the OAuth limit is 5,000) |
| App inactive, every window closed, or only the menu bar in use | every 5 min |
| App becomes active, **Refresh Inbox** (⌘R), or a mutation calls `refreshNow()` | at once, but at least 5 s after the previous request |
| The menu bar popover opens and the rows are 30 s old or more | at once, with the same 5 s spacing |
| HTTP 429 or a `RATELIMITED` GraphQL error | the longest of `Retry-After`, the budget reset time, and an exponential backoff of 60 s doubling to 30 min |
| A successful response says a budget is spent | the `X-RateLimit-*-Reset` time |

Change both intervals under **Settings → General → Check the inbox every**. Anything below 30 s counts as 30 s. `LinearInboxClient` reads `X-RateLimit-Requests-*`, `X-RateLimit-Complexity-*`, and `X-Complexity` on every response. The scheduler diffs each successful poll against the previous rows. Each successful poll also goes to local notifications (below). The sidebar footer shows "Synced 12s ago", or the retry time while rate limited.

`AppInbox` (in `LinUIFeatures`) owns the poller, not the window. It starts at launch, follows the sign-in state, and applies Settings changes as they happen, so polling and token refresh keep running after the main window closes.

The scheduler takes a `PollClock`. Tests use a manual clock, so the backoff and hourly request count are checked without waiting.

Linear's schema also has `notificationCreated` / `notificationUpdated` / `notificationArchived` subscriptions over `wss://api.linear.app/graphql`. They are undocumented and unverified with an OAuth token, so LinUI does not use them. [docs/realtime-subscriptions.md](docs/realtime-subscriptions.md) has the evidence, the probe script to run with a real token, and the question for Linear.

## Offline cache

Signed in, the window draws the last synced inbox and the issues you opened before the first poll returns, so a launch without network still shows them. `SwiftDataWorkspaceCache` (in `LinUIFeatures`) keeps them in a SwiftData store per workspace, under `~/Library/Application Support/<bundle id>/Account/WorkspaceCaches/<workspace id>/` (`SwiftDataWorkspaceCaches`). The single store older builds wrote (`Account/WorkspaceCache/`) is read until its grant moves to its workspace, then deleted:

| Model | Holds |
| --- | --- |
| `CachedInboxItem` | one inbox row |
| `CachedBucket` | one sidebar bucket, its order, rows, and unread count |
| `CachedIssue` | one opened issue; its comments are deleted with it |
| `CachedComment` | one comment of an opened issue, with its thread parent and position |
| `CachedWorkspaceInfo` | the owning Linear user ID, the last sync time, and the format version |

Each row keeps its key columns as attributes and the rest as the JSON of the `LinUICore` model (`InboxItem`, `IssueDetail` without its comments, `IssueComment`, `BucketRecord`), so the Linux tests cover the encoding. A row that no longer decodes makes the launch wipe the cache and start empty; a store with another `WorkspaceCacheFormat.version` is dropped.

After every successful poll, `WorkspaceReconciler` (in `LinUICore`) works out the writes:

- rows in the poll are inserted or updated
- cached rows missing from the poll (archived) are deleted
- snoozed rows (`snoozedUntilAt` in the future) are deleted until they wake
- an opened issue is deleted once no remaining row points at it

`IssueDetailStore` writes each issue it fetches and starts with the cached ones, so an opened issue draws offline and refreshes when the network answers.

Each cache belongs to one workspace and its Linear user. When the account loads, the cache is told both (`workspace id/user id`, since the same person has a different user id in every workspace); a cache written for anyone else is deleted. Signing out of the workspace, a refused refresh token, and a launch that finds no saved sign-in for it all wipe it: every row is deleted and the store directory is removed. It also sits in the account directory that the sign-out purge deletes. A poll still in flight during sign-out writes nothing. The sample workspace is never cached.

## Debug data export

Some rows show placeholders instead of data: "Pull request", "Document" or the raw `type` as the title, "Linear" as the actor, no comment. To tell whether Linear left the data out or LinUI dropped it, right-click one or more rows and choose **Export Debug Data…** (or **Copy Debug Data** for one row), or choose **Help › Export Debug Bundle…** for the whole inbox. The zip holds, per row, the raw GraphQL node, the decoded `InboxItem`, the cached record, the display fields and a report of nil and fallback fields, plus the query document, app version, build SHA, macOS version and recent log lines. Tokens, `Authorization` headers and cookies are always removed; names and emails are hashed by default. Raw responses come from an in-memory capture buffer while Settings › General › Developer is on, and from a re-fetch otherwise. Details and the file layout: [docs/debug-export.md](docs/debug-export.md).

## Menu bar

LinUI keeps an inbox tray in the menu bar with the unread total next to it. The number is the sidebar's **All** unread count and shows 99+ above 99. Click it for a popover with:

- the 8 newest notifications, each with an unread dot, the actor, what happened, the issue, and a project tag
- an **All / Mentions / Reviews** filter. Mentions are rows whose Linear `type` names a mention (`issueMention`, `issueCommentMention`, …). Reviews are pull request rows plus `issueReviewRequested`.
- **Mark all read**, which marks every unread row in the current filter, not only the 8 shown
- **Open LinUI** (⌘O), plus Refresh, Settings… and Quit under the ⋯ menu
- an **Agent sessions** button (⌥⌘A) that opens the floating panel below, with the number of Linear agent sessions running

Clicking a row opens the main window on that notification through the same `linui://inbox/<id>` link a notification banner uses: the open window selects the row in its bucket, or a new window opens when every window is closed.

Closing the last window leaves LinUI running in the menu bar, and it leaves the Dock and the app switcher until a window opens again. `AppInbox` owns the poller and the optimistic `InboxController`, so polling, token refresh, the offline cache and local notifications keep working with no window, and the badge, the popover and the sidebar always show the same rows. To quit, use **Quit LinUI** in the popover's ⋯ menu, or ⌘Q while the window is open. **Settings → General → Open LinUI at login** registers the app with `SMAppService`. If macOS asks for approval, Settings links to Login Items. The setting is stored by macOS, so a change made in System Settings shows up in LinUI too.

Linear has no mutation that marks the whole inbox read (`notificationMarkReadAll` is scoped to one issue or project). `LinearInboxActions.markRead` sends one request with an aliased `inboxNotificationUpdate(id:, input: { read: true })` per row, in batches of 50. Each call marks a whole notification stack read, the way the inbox groups it. `InboxController.markRead(ids:)` changes the rows at once; the main window's Mark all as read uses the same call. If Linear refuses, they turn unread again and the popover and window show the error.

## Replies

A comment or mention notification has a reply box under the notified comment, and every comment thread in the issue's activity has one at its end. Type Markdown and press ⌘↩, or click **Send**. `LinearCommentClient` sends `commentCreate(input: { id, issueId, parentId, body })`.

- `parentId` is always the thread's top-level comment. Linear's web app nests replies one level deep, so a reply to a reply goes under the same top-level comment. The inbox query asks for the notified comment's `id` and `parent { id }` to find it.
- The reply appears in the thread as soon as you send it, marked "Sending…". The client picks the comment's UUID, so the row keeps its ID when Linear confirms it.
- If the send fails, the row is removed, the text goes back into the box, and the error shows under it. Text typed while it was sending is kept after the restored reply.
- `ReplyComposer` keeps drafts per thread for the life of the window, so switching notifications and coming back leaves a half-written reply in place.

## Agent sessions

**View › Agent Sessions** (⌥⌘A), the sparkle in the main window's toolbar and the menu bar popover open one floating panel with two tabs:

- **Linear agents**: the sessions of agents delegated or mentioned in Linear, such as Paws, Cursor or Codex.
- **Local agent**: Codex runs LinUI starts itself for triage, Guides and review suggestions. See [local agent runs](#local-agent-runs) for controls and transcript storage.

The panel is an `NSPanel` separate from the inbox window (`AgentSessionsPanelController`). It doesn't activate LinUI or take the keyboard unless you click into a reply or steering field. It floats above other windows until you unpin it, it can be resized, and it reopens where you left it. Escape closes it.

The Linear agents tab lists the workspace's newest 50 sessions: agent, issue, title, age and a status pill worded like Linear's (`pending`, `active`, `stopping`, `awaitingInput`, `complete`, `error`, `stale`). The filters are **Mine** (sessions you started), **This issue** (the issue open in the main window), **All** and a status menu. Selecting a session shows its timeline: thoughts collapsed, actions with their results, responses as Markdown, errors, and the agent's open question under its plan. **Open in Linear** opens `session.url`, and each GitHub pull request in the session's `externalLinks` gets a button. The reply box posts a comment in the session's thread (`commentCreate` with the thread's top-level comment as `parentId`); Linear turns it into a prompt for the agent, and the next refresh shows it in the timeline.

The toolbar sparkle and the menu bar button show the combined count of running local sessions and Linear sessions that are `active` or `awaitingInput`. An issue with such a session shows a chip ("Paws working", or "Paws needs input") that opens the panel on it.

The Linear agents tab has no Stop button. Linear's public API has no mutation that lets a user's token stop or dismiss a session (its own Stop button sends a `stop` signal LinUI can't create), so stopping happens in Linear. LinUI needs no OAuth scope beyond `read,write`. Details, and why the panel polls rather than subscribes, are in [docs/agent-sessions.md](docs/agent-sessions.md).

## GraphQL client

`LinearGraphQL` is a typed client for Linear's GraphQL API, generated by [Apollo iOS](https://github.com/apollographql/apollo-ios) 2.5.0. `Notification` is an interface with many concrete types, so the `InboxNotification` fragment has a type case for each one the inbox shows (`asIssueNotification`, `asProjectNotification`, `asPullRequestNotification`, `asDocumentNotification`, `asInitiativeNotification`). Other types still decode with the shared fields, and enum values added to the schema later decode as `.unknown`.

```swift
let client = LinearClient(tokenStore: tokenStore)
let inbox = try await client.fetch(LinearSchema.InboxQuery(first: 50, after: nil))
try await client.perform(LinearSchema.UpdateNotificationMutation(id: id, input: .init(readAt: "2026-12-01T09:30:00Z")))
let budget = await client.latestRateLimit
```

`LinearClient` sends every request through `AuthorizedTransport`, so it carries `Authorization: Bearer` from the `TokenStore` and gets the same refresh-and-retry on a 401 as the rest of the app. Signed out, it throws `TokenStoreError.signedOut` before anything is sent. Other failures are `LinearClientError` (in `LinearAPI`, so Linux tests cover the mapping):

| Case | When |
| --- | --- |
| `.unauthorized(message:)` | HTTP 401 after the refresh retry, or an `AUTHENTICATION_ERROR` GraphQL error |
| `.rateLimited(_:message:)` | HTTP 429, or a `RATELIMITED` GraphQL error (Linear also sends those with HTTP 400). Carries `RateLimitedError` with `Retry-After` and the rate-limit headers, the type `PollScheduler` backs off on. |
| `.http(statusCode:message:)` | Any other non-2xx status |
| `.graphQL(_:)` | The response had errors and no data. With partial data, `fetch` returns the data. |

`latestRateLimit` holds the `X-RateLimit-Requests-*`, `X-RateLimit-Complexity-*` and `X-Complexity` values of the most recent response that had them.

The app's inbox still loads through the hand-written `LinearInboxClient`. Moving features onto `LinearClient` is separate work.

### Regenerating

Generated code is checked in under `Sources/LinearGraphQL/Generated`, so a checkout builds without running codegen or downloading the schema. CI runs `mise run codegen` on macOS and fails if the output differs from what is committed.

`mise run codegen` is deterministic. Its inputs are pinned:

- Linear's `schema.graphql` from a fixed commit of [linear/linear](https://github.com/linear/linear), checked by SHA-256 (`LINEAR_SCHEMA_COMMIT` and `LINEAR_SCHEMA_SHA256` in `Scripts/codegen.sh`)
- `apollo-ios-cli` 2.5.0, the same version as the runtime pinned with `exact:` in `Package.swift`, checked by SHA-256. The script fails if the two versions differ.
- the documents in `GraphQL/Operations` and `apollo-codegen-config.json`

Downloads are cached in `.build/codegen`. To add an operation, add a `.graphql` file under `GraphQL/Operations`, run `mise run codegen`, and commit both. To move to a newer schema, update `LINEAR_SCHEMA_COMMIT` and `LINEAR_SCHEMA_SHA256`, regenerate, and commit. To upgrade Apollo, change the version in `Package.swift` and `Package.resolved`, `APOLLO_IOS_VERSION` and `APOLLO_CLI_SHA256` together. The Linux build also needs that tag's commit in `Scripts/codegen-linux/run-cli.sh`.

Do not edit generated files by hand. The custom scalar files (`Generated/Schema/CustomScalars`) are the exception: Apollo creates them once and never overwrites them. They keep Linear's `DateTime` and `TimelessDate` as `String`.

### Linux

Apollo publishes the CLI for macOS only, because its GraphQL frontend uses Apple's Objective-C JavaScriptCore API. On Linux, `mise run codegen` builds the same tagged `apollo-ios-codegen` source in Docker (`Scripts/codegen-linux`). It swaps the Apple-only pieces for stand-ins: a `JSContext`/`JSValue` shim over WebKitGTK's JavaScriptCore C API, a Swift port of InflectorKit, and swift-crypto for CryptoKit. Two runs give byte-identical output, and the macOS CI check compares it with Apollo's own binary. The first Linux run takes a few minutes to build the CLI.

The Apollo runtime does not build on Linux, so `LinearGraphQL` and its tests compile only on macOS. `LinearAPI` (errors, rate-limit parsing, token store) still builds and tests on Linux. SwiftPM on Linux would drop the macOS-only `apollo-ios` pin from `Package.resolved` when it resolves, so `mise run build` and `mise run test` pass `--force-resolved-versions` there. Do the same when you call `swift` directly on Linux.

## Inbox actions

Read, unread, snooze, and archive are in the toolbar, in the list's context menu, and in the **Notification** menu:

| Action | Shortcut | Linear mutation |
| --- | --- | --- |
| Mark as read / unread | ⇧⌘U | `inboxNotificationUpdate(id, input: { read })`, applied to the whole notification group |
| Snooze 1 hour / tomorrow / next week | ⌃⌘1 / ⌃⌘2 / ⌃⌘3 | `inboxNotificationUpdate(id, input: { snoozedUntilAt })` |
| Snooze until a custom time | ⌃⌘S | same |
| Archive | ⌘⌫ | `notificationArchiveAll(input: { id })`, applied to the whole notification group |
| Archive all for this issue | ⇧⌘⌫ | `notificationArchiveAll(input: { issueId })` |
| Undo archive | ⌃⌘Z or the Undo banner, for 5 seconds | `notificationUnarchive(id)` for each archived notification |

Tomorrow and next week end at 9:00 local time. Next week means the coming Monday, or the Monday after that when today is Monday.

Every action changes the list and the sidebar's unread counts at once, then calls Linear. If the call fails, the row goes back to how it was and a banner shows the error. The banner hides after 8 seconds, but a warning button stays in the sidebar footer (and the error in the menu bar) until you dismiss it. A poll that arrives while a call is still running keeps the local change on top. Once Linear confirms a change, the controller asks for a poll right away (`refreshNow()`). A confirmed change also stays applied on top of later polls until one of them shows it (the row read or unread, gone after archive or snooze, back after undo), so a poll that left before the mutation landed, or that Linear answered before the change reached the inbox, doesn't bring the old state back. If polls still disagree 5 minutes after Linear confirmed it, the server wins. `InboxController` in `LinUICore` holds this logic. Signed in, `LinearInboxActions` in `LinearAPI` sends the mutations through the same `AuthorizedTransport` as the inbox poll. It is hand-written like `LinearInboxClient`, because read, unread and snooze use the group-level `inboxNotificationUpdate`, which is not among the generated `LinearGraphQL` operations. The sample workspace keeps changes in `SampleInbox`, which also answers its polls, so an archived sample row stays archived.

**Settings → Mark notifications as read when opened** (on by default) marks a row read when you select it. With the Unread filter on, the open row stays in the list after it is marked read. Rows picked into a multi-selection are not marked read.

### Mark all as read and multi-select

The check-mark button in the list header is **Mark all as read** for the inbox on screen: All, one project, No project or Other. It marks the unread rows that inbox lists with its All / Unread filter, and is disabled when there are none. Muted rows are only in Muted, so it never marks them. The menu bar popover keeps its own **Mark all read**, scoped to its own filter.

The inbox and Muted lists multi-select: ⌘-click adds or drops a row, ⇧-click selects a range, and ⌘A (Edit › Select All) selects every listed row. The detail pane shows the row picked last (`InboxMultiSelection` in `LinUICore`). With two or more rows selected, a bar above the list, the context menu, the toolbar and the **Notification** menu offer **Mark as read**, **Mark as unread** and **Archive** for all of them. ⇧⌘U marks them all read while any is unread, else all unread, and ⌘⌫ archives them. Snooze and Archive all for issue stay single-row. In Muted, bulk actions apply to the Linear rows of the selection, not to review rows.

| Bulk action | Linear mutation |
| --- | --- |
| Mark as read / unread | one aliased `inboxNotificationUpdate(id:, input: { read })` per row, 50 per request (`LinUIMarkRead`, `LinUIMarkUnread`) |
| Archive | one aliased `notificationArchiveAll(input: { id: })` per row, 50 per request (`LinUIArchive`) |
| Undo archive | `notificationUnarchive(id)` for each archived notification |

A bulk change is one optimistic change: every row changes at once, and a failed request puts all of them back and shows the error banner. A bulk archive has one undo, "Archived N notifications", for the usual 5 seconds or ⌃⌘Z. There is no Delete: Linear's API has no mutation that deletes a notification (`notificationSubscriptionDelete` is about subscriptions), so Archive is the way to remove rows. The sample workspace's `SampleInbox` handles the same batched calls in memory.

`FinearBulkInboxTests` runs the same paths against [finear](https://github.com/pmdroid/finear): it marks all read in one project, archives rows from several inboxes together, undoes, and marks a selection unread, checking finear's inbox after each step. It is skipped unless `LINUI_FINEAR_URL` points at a freshly seeded finear's GraphQL endpoint (for example `LINUI_FINEAR_URL=http://127.0.0.1:4471/graphql swift test --filter FinearBulkInboxTests`), and it needs a finear with `inboxNotificationUpdate`.

## Local notifications

After every successful poll, `AppInbox` hands the polled rows and the poll's `InboxDiff` to `InboxNotifier`. A poll that changed nothing is skipped. Otherwise `NotificationPlanner` checks the rows against a ledger saved in `UserDefaults` (`notifications.ledger`, purged on sign-out). The first poll after install or sign-in only records what is already there. After that, a row gets at most one banner: it must be new, unread, not snoozed, no older than the newest row seen minus 10 minutes, and in a category that is switched on. The age check keeps old rows quiet when archiving newer ones pulls them into the first page. Rows are recorded even when their category is off, so turning it on later does not replay them. Each poll posts at most five banners, plus one summary banner for the rest. A banner is withdrawn when its row is read elsewhere.

**Settings → Notifications** has a main switch and toggles for mentions, assignments, reviews, comments and replies, status changes, and other activity. `AlertCategory` picks the category from Linear's reason (`Notification.category`, such as `commentsAndReplies`), and from the row's `NotificationKind` when there is no reason it knows.

A banner has **Mark read** and **Open**. Mark read goes through the shared `InboxController` in `AppInbox`, like the toolbar button, so it works with every window closed. Clicking the banner, or choosing Open, opens `linui://inbox/<notification id>`. The window selects that row in its own bucket, and waits for the next poll if the row is not loaded yet.

Notifications need the app bundle. Run `mise run build` and open `build/LinUI.app`. A bare `swift run` has no bundle identifier, so notifications stay off. **Settings → Notifications → Send Test Notification** posts your newest unread row so you can try the actions.

## Issue detail

Selecting a notification loads its issue in the detail column, from Linear when signed in and from the sample workspace otherwise. `IssueDetailQuery` fetches the fields, the first 100 comments, relations in both directions, and attachments in one request. Linear rejects any single query whose complexity estimate is over 10,000. Finear, the local Linear mock, scores this one at 1,235. `LinearIssueDetailFetcher` is hand-written like `LinearInboxClient` and sends through the same `AuthorizedTransport`.

Comments come back as a flat list with `parentId`, and `CommentThreading` rebuilds the threads (the same grouping replies use). A nested `children` connection inside `comments` would multiply the cost by the page size twice. `LinearIssueDetailFetcher` follows the comment cursor 100 at a time, up to 20 pages, so the comment a notification points to is loaded even on long issues. A comment notification opens on the Activity tab, which scrolls to that comment and highlights it. Resolved threads start collapsed unless they hold it.

An attachment counts as a linked pull request when its `sourceType` is `github` and it has a PR number, either in `metadata.number` or in a `/owner/repo/pull/N` URL. The Review tab is enabled only when the issue has one.

### Pull request notifications

A notification about a pull request opens the pull request instead of the issue: every `PullRequestNotification` (review requests, comments, mentions, approvals, requested changes, merges) and `issueReviewRequested`. The message shrinks to a one-line banner (who, what, a short quote, when), and the rest of the column is the same inline review as the Review tab and the Reviews pane: the header (title, author, `owner/repo`, branches, CI checks, linked issue), Guide | Diff with Grouped / By file, and the submit bar. Other issue notifications keep the message card and the issue tabs.

`InboxPullRequestTarget` picks the pull request: a GitHub pull request URL on the row, else the first GitHub pull request linked to the row's issue, which loads first. Linear gives a `PullRequestNotification` only an opaque `pullRequestId` (docs/api-findings.md), so such a row without an issue shows why LinUI can't open it, with Open in Linear, and Connect GitHub when GitHub isn't connected. Without GitHub, a resolved pull request shows the connect prompt with links to the guided review and the issue in Linear.

The header's CI badge reads the head commit's check runs (`GET /repos/{owner}/{repo}/commits/{sha}/check-runs`), which needs the GitHub App's **Checks: Read** permission. Without it the badge is left out and everything else loads.

`IssueDetailStore` keeps up to 200 issues in memory. Reopening an issue draws the cached copy on the first frame and swaps in the fresh copy when the refresh returns. If the refresh fails, the cached copy stays on screen with the error. The cache does not persist across launches yet.

## Reviews

The **Reviews** bucket comes from GitHub, not from Linear's inbox. It has two tabs:

- **Review requested**: `GET /search/issues?q=is:pr is:open archived:false review-requested:@me`. A pull request leaves this tab once you submit a review. Its unread count is the sidebar badge.
- **Authored**: the same search with `author:@me`.

A third search, `user-review-requested:@me`, lists only the pull requests that ask you personally. A requested pull request in it is `direct`, one missing from it reached you only through a team (`teamOnly`). When that search fails, times out or passes 1,000 results, every request is `unknown`. The built-in inbox rule hides `teamOnly` rows (see Inbox rules and [docs/review-requests.md](docs/review-requests.md)).

Each search pages 100 results at a time, up to GitHub's limit of 1,000 results. Linked issues come from one Linear query, `attachments(filter: { url: { in: [...] } })`, sent for every 50 pull requests when the GitHub results change. A row shows the issue identifier and its project, and opening a row goes straight to the review pane.

GitHub search has no read state, so LinUI combines two sources:

- a local seen mark set when you open a row
- Linear review notifications on the linked issues

A row is unread when the pull request was updated after you last opened it or read a linked Linear notification. It is also unread when a linked Linear review notification arrived after you last opened it and is still unread.

Polling follows GitHub's rate-limit guidance:

- It polls every 2 minutes and never more often than once a minute. Each poll costs three search requests out of 30 a minute.
- The first page of each search is sent with `If-None-Match`. A `304` reuses the last list and does not count against the primary limit.
- When `x-ratelimit-remaining` can't pay for the next poll, LinUI waits until `x-ratelimit-reset`.
- After a 403 or 429 rate-limit answer, it waits for `retry-after` or the reset time. With neither, it waits a minute and doubles the wait each time, up to 30 minutes.

Signed in to Linear, `RootView` passes `ReviewQueueSync.live` to `MainWindow`. It sends the searches through `GitHubAuthorizedTransport`, so the GitHub token refreshes like every other GitHub call, and the link lookup through Linear's `AuthorizedTransport`. Without a GitHub account, the Reviews list shows the connect prompt, and connecting restarts the poller at once. Opening a row also marks its linked Linear review notifications read through `InboxController`. Seen marks are kept in `UserDefaults` (`reviews.seenMarks`), pruned when a pull request closes, and purged on sign-out. The sample workspace shows sample Northwind pull requests.

## Inbox rules

Local rules hide or archive notifications before LinUI shows them. **Settings › Filters** lists them in the order they apply: switch each on or off, drag to reorder (or Move Up / Move Down in the context menu), and add, edit or delete rules. The first enabled rule that matches a row decides what happens to it.

A rule matches on any mix of Linear's notification `type` (such as `issueStatusChanged`), LinUI's kind, project, Linear team, actor, bot actors, labels and how a review request reached you. Each condition that is set must match, and a condition the row has no data for doesn't match, so the row stays visible. A rule without conditions matches nothing. The inbox query loads each issue's `team` and its first 10 `labels` for this.

- **Hide from inbox** (mute) is local and reversible. Muted rows leave All, the project lists, Reviews, the unread badges, the menu bar and local notifications, and move to **Muted** (below). Turning the rule off brings them back.
- **Mute (no badges or alerts)** keeps rows listed in All and in their project, but leaves them out of every unread count, the menu bar (list and badge), local notifications and triage. It applies only when no hide or archive rule matches the row, whatever the order. It doesn't apply to GitHub Reviews rows.
- **Archive in Linear** archives each row's notification group once, with the usual undo banner. GitHub Reviews rows can't be archived in Linear, so the rule hides them instead.

A rule can **end automatically** at a set time (the editor's **Ends automatically**). LinUI deletes it when the time comes, without a relaunch.

### Muting and hiding a project

Right-click a project in the sidebar:

- **Mute › For 1 Hour / Until Tomorrow / Forever** adds a project-only Mute rule (Until Tomorrow ends at 9:00 the next day, like Snooze). The project stays in the list, dimmed with a bell-slash, and selecting it still lists its notifications, each with a bell-slash. **Unmute** removes the project from its Mute rules.
- **Hide** adds a project-only Hide from inbox rule. The project leaves the Projects list and its rows leave All for **Muted**. Hidden projects are listed in the collapsed **Hidden** section at the bottom of the sidebar, where **Unhide** brings them back (still muted, if they were).

Any enabled, unexpired rule whose only condition is one or more projects counts, so a rule added, edited, turned off or deleted in Settings › Filters has the same effect as the menu. The rules are per workspace like the others (`InboxRules`, `ProjectRuleState` in `LinUICore`).

The built-in rule, **Team and CODEOWNERS review requests**, is on by default. It can be edited or turned off but not deleted. It hides Review requested rows that reached you only through a GitHub team. A request that also names you stays, and so does any request LinUI can't classify. Linear's own review-request notifications can't be classified through its public API, so they always stay. Linear › Settings › Account › Code & reviews › **GitHub team review requests** stops them at the source.

### Muted

The **Muted** bucket in the sidebar lists every row a mute rule hides, Linear notifications and GitHub Review requested rows together, so nothing a rule hides is lost. Its number is how many rows are muted, not an unread count, and no other badge counts them. The menu bar doesn't show Muted. The list groups rows by the rule that hid them (**By rule**) or shows them newest first (**All**).

Opening a muted row shows the full message and issue, or the pull request, under a **Muted by rule** card that names the rule and says why it matched:

- **Show anyway** puts this one row back in its inbox and leaves the rule on for every other row. The exception is saved with the rules (`InboxRules.shownAnyway`, at most 500).
- **Unmute and turn off rule** turns the rule off, which brings back every row it hid.
- **Edit rule…** opens the rule editor in the main window.

Read, snooze and archive work on muted Linear rows as anywhere else, from the toolbar, the context menu and the keyboard. Rows an **Archive in Linear** rule matches are not in Muted: they are archived in Linear like any other notification. With nothing muted, the list explains what Muted is for, and **Edit Rules…** (also Return) opens **Settings › Filters**.

`InboxRules` saves the rules with the Linear user id under `account.inboxRules` in `UserDefaults`. Sign-out deletes them with the other account data, and a different user starts from the defaults. The model, the evaluator and the Muted list model (`InboxRule`, `InboxRuleEngine`, `MutedInbox`) are in `LinUICore/Filters` and tested on Linux.

## Triage agent

LinUI can hand inbox triage to an AI agent. The agent only answers: it never writes to Linear or GitHub, and LinUI turns its answers into suggestions you apply or dismiss. `LinUIAgent` holds the pieces, all tested on Linux.

- `AgentBackend` starts a session, and `AgentSession` sends a prompt with context (`AgentPrompt`) and returns an `AgentReply`. When the prompt has an `outputSchema`, the reply is parsed as JSON (`AgentReply.structured`), with or without a Markdown fence around it. `cancel()` stops a prompt and `shutdown()` stops the backend. Failures are `AgentError` values whose descriptions read as sentences.
- `ACPBackend` speaks the [Agent Client Protocol](https://agentclientprotocol.com) version 1 as a client: `initialize`, `session/new` (in an empty folder under the temporary directory, without MCP servers), `session/prompt` and `session/cancel`, as newline-delimited JSON-RPC. It advertises no file system or terminal capability, answers `fs/*` and `terminal/*` requests with "method not found", and rejects every `session/request_permission`. `ProcessTransport` runs the agent as a child process on macOS. iOS can't start processes, so the iPhone and iPad app has no Agent settings.
- The default backend is [`codex-acp`](https://github.com/agentclientprotocol/codex-acp) (`npm install -g @agentclientprotocol/codex-acp`, then `codex login` once). LinUI starts it with `INITIAL_AGENT_MODE=read-only`. Apps opened from the Dock don't get the shell's `PATH`, so `AgentBinaryLocator` also looks in the Homebrew, npm, Bun, Volta, mise and nvm folders, and puts the binary's folder first in the agent's `PATH` so its `node` is found. If the binary is missing, Settings shows how to install it and the rest of LinUI works as before.
- Claude Code over ACP, an OpenAI-compatible API and Apple's on-device model are listed in Settings as **Later**. Each one needs an `AgentBackend` and a case in `AgentBackends.make`.

**Settings › Agent** turns the agent on and picks the backend, the binary path (empty means `codex-acp` from the folders above), extra arguments (split like a shell) and shows whether the binary was found. The privacy note says what the agent gets: for triage, notification text, issue titles, descriptions and comments, and linked pull request metadata; for guided review, the pull request's title, description, commit messages and diff, and the linked issue. The note is versioned (`AgentPrivacyNote.version`, now 2); when it changes, an older acknowledgement no longer counts, and Settings asks you to read the new note before the agent runs again. Codex runs on the Mac but usually sends that text on to OpenAI through your Codex, ChatGPT or API login. Turning the agent on shows the note and asks you to acknowledge it. `AgentPreferences` saves the settings with the Linear user id under `account.agent` in `UserDefaults`, so they are per account and sign-out deletes them.

### Inbox triage

`TriageCoordinator` (in `LinUIAgent/Triage`) runs after every poll and every rule change:

- **What goes out.** It picks unread rows that no mute or archive rule hides and that the agent hasn't seen at their current revision (Linear's `updatedAt`, or `createdAt` for rows cached before LinUI asked for it). It takes the newest 40 and sends them in batches of 8 over one agent session, with 2 seconds between prompts, so a 50-row inbox is a few prompts to one process. Each notification goes as a small JSON object (`TriagePrompt.context`), with issue detail only when LinUI already has it cached. Settings › Agent lists every field from `TriagePrompt.sentFields`, so the list can't drift from the code.
- **What comes back.** The reply schema belongs to LinUI (`TriageSchema`): `priority` (urgent, soon, later, ignore), a one-line `summary`, an optional `reason`, and up to 4 `actions` from a fixed set: `archive`, `snooze` with a `SnoozePreset`, `mark_read`, `reply` with a draft, `open_pr`, `open_issue`, `assign` (to you). Unknown actions, actions the row can't take (no linked PR, no comment to reply to) and entries without a known priority are dropped.
- **Nothing is written by the agent.** Rows show the priority, the summary and action chips, and the detail pane shows a suggestion card. Archive, snooze, mark read and assign open a confirmation dialog and then use the same `InboxController` calls as the toolbar (assign uses `issueUpdate`). Reply only puts the draft in the composer; it is sent when you send it. Dismiss hides the suggestion, and that revision isn't triaged again.
- **Failures are quiet.** A failed prompt marks its rows "Triage unavailable", the list banner says why and offers Retry, and triage waits 5 minutes before trying on its own. The inbox works the same with triage on, off or failing.
- Results are kept per Linear user under `account.triage` in `UserDefaults`, so a relaunch doesn't send the same rows again and sign-out deletes them.
- The sample workspace uses `SampleTriageBackend`, a built-in rule-of-thumb agent, so triage can be shown offline without Codex.

### Guided review

`LinUIAgent/Guide` makes LinUI's own Guide for a pull request: the changed files grouped into ordered sections (core change, supporting code, tests, config, generated and low-signal files), each with a title and a short explanation, plus an overview, risk notes and a reading order. Linear's own guided review has no API LinUI can call (docs/guided-review-spike.md). `GuideGenerator` sends `GuidePrompt` with `GuideSchema.outputSchema` through the same `AgentBackend`, only while the agent is on and the privacy note is acknowledged; otherwise it returns `.agentOff` and sends nothing. `GuideValidator` checks every reply against the diff and fails closed. The schema, the prompt and the validation rules are in [docs/guided-review.md](docs/guided-review.md). The issue's Review tab shows the Guide as ordered, collapsible groups (see [Pull request diff](#pull-request-diff) below). While the agent is on, an inbox row whose issue links a GitHub pull request shows one line from that pull request's Guide, the first sentence of its overview. The Review tab and the inbox rows share one Guide per push: it is stored on disk under the pull request's head commit and the Guide schema version, so the agent is asked at most once per push, and the Guide is still there after LinUI restarts (see [One line on inbox rows](docs/guided-review.md#one-line-on-inbox-rows)).

### Local agent runs

- **What is recorded.** Triage passes, Guides (Review tab and inbox row summaries) and review suggestions each become one run in `AgentRunLog`, with the job ("Guide · atlas-sync#1287"), status, duration and backend. `AgentRunLog.record` hands the job a wrapped backend, so every prompt and every ACP `session/update` lands in the run's transcript as it arrives: reply chunks (shown as Markdown), thoughts (collapsed), tool calls and their results, the plan, token or context use, and the `session/request_permission` requests LinUI refused. `AgentSession.prompt(_:events:)` delivers them as `AgentSessionEvent`s; `prompt(_:onText:)` still gets only the reply text.
- **Controls.** Stop sends `session/cancel`, cancels the job's task and refuses it new sessions, so a Guide doesn't retry or move on to its next part. Retry runs the job again through its owner (the open review's Guide or suggestion, or triage). A steering note ("regroup tests separately") regenerates a Guide or suggestion with the note as the prompt's last item, replacing it the way Regenerate does. Copy puts the transcript on the clipboard, and Open goes to the pull request or the inbox. Nothing here writes to Linear or GitHub.
- **Privacy.** Nothing is recorded while the agent is off or its privacy note isn't acknowledged; the tab says so. The last 20 finished runs are saved per Linear user under `Application Support/<bundle id>/Account/AgentSessions`, which sign-out deletes. Before saving, `AgentLogRedaction` drops the prompt's context bodies (diff, description, comments), code fences, diff hunks and long tool output, unless Settings › Agent › **Keep diffs in saved agent session logs** is on.

## Live windows

**Settings › Experimental › Live windows** (macOS, off by default) shows live pictures of other apps' windows in a collapsible, resizable panel on the trailing side of the main window, or in floating overlays, so Google Chrome and Grok Bot stay in view, and usable, while you review.

- **Which apps.** Google Chrome is matched by its bundle id, `com.google.Chrome`. Grok Bot is matched by its app name at runtime (ignoring case, spaces and punctuation), so LinUI uses whatever bundle id the running app has. The **Watched apps** list in the tab adds other apps by name and/or bundle id, removes them, and restores the two defaults. A bundle id is matched first, then the name. When several running apps match, regular apps win over background ones; if that still leaves more than one, the tile asks which one and remembers it.
- **Which window.** An app's only on-screen window is shown. With several, the tile's **Window** menu picks one, and LinUI remembers it (by window id, then by title after the app relaunches) while it is still open. Empty states cover an app that isn't running, a window that is minimized or on another Space, and a window that closed, each with **Try Again** or a way to pick another window. A stream that doesn't start or stops with an error says so and isn't retried until you ask.
- **Interaction.** A click in a picture starts interacting with that window: the picture gets an accent **Interacting** outline, and clicks, drags, scrolls and keys in it go to the window. **Esc** gives the keyboard back to LinUI (⇧Esc sends Esc to the app), as does clicking anywhere else in LinUI or switching apps. While interacting, ⌘ shortcuts go to the app too (⌘C copies there), except ⌘Q. Without a picture, or with Accessibility off, a click activates the app (`NSRunningApplication.activate`) as before.
- **Accessibility.** Posting events to another app needs it. LinUI never checks or asks while the switch is off, and never just for watching. The first click in a picture shows why it is needed, with **Allow…** (macOS's prompt via `AXIsProcessTrustedWithOptions`, shown once), **Open System Settings** (Privacy & Security › Accessibility) and **Not Now**. Denied or not now, pictures stay view-only and a click brings the app to the front; the footer's **Allow Interaction…** shows the explanation again. LinUI checks again, without prompting, when it becomes active. `App/Info.plist` has `NSAccessibilityUsageDescription`.
- **Delivery.** The default keyboard path posts to the target process. The default pointer path posts through WindowServer and requires the source window to be hittable at the mapped point. **Raise the window briefly** activates the source for forwarding and then requests focus back to LinUI. **Exact browser input (CDP)** gives supported browser pages a direct pointer path.
- **Coordinates.** `LiveStreamGeometry` (LinUICore) maps a point in the picture to the window: through the Fit letterbox or the zoom and pan, then into window points. ScreenCaptureKit scales the window into the stream keeping its aspect ratio, so after a window resize the frame is letterboxed until the stream is resized; the picture is drawn so the window's part of the frame lands where the mapping expects it. Neither display's Retina scale enters the mapping; it only sets the stream's pixel size. The window's origin comes from `SCWindow.frame` and is looked up again with `CGWindowListCopyWindowInfo` before each event, in case the window moved. Both, like `CGEvent` locations and Accessibility positions, use the CoreGraphics global space (top left of the main display, y down), not AppKit's bottom-left one.
- **Text and IME.** The stream view has no input context, so LinUI's input method doesn't compose anything: each key's virtual key code goes to the app with its characters, and the app's own input method composes (dead keys, Japanese and Chinese input). Its candidate window appears at the real window, which may be behind LinUI.
- **Known limits.** Menus, pop-ups, tooltips and sheets the app opens are separate windows: they open at the real window's position and aren't in the picture. Drag and drop between the picture and other apps doesn't work. Apps that only take keys while they are the active app (many do) need the raise fallback; scrolling momentum and hover depend on the app accepting posted events. Holding ⌥ over an overlay makes it click-through, so ⌥-clicks can't be sent to an overlay's window.
- **Layout.** The bar on the panel's leading edge sets its width, and the bar between two tiles shares the height between them. Each tile has **Fit**, **100%** (one window point per screen point), **−** and **+**, and a pinch zooms around the pointer; scrolling pans a zoomed picture while you aren't interacting. A tile collapses to its header, and the eye hides it. The panel header has a button per watched app that shows or hides it, and the **View** menu has **Live Windows Panel** and a **Show** item for each app. The panel width, the split, each tile's zoom, and which apps are hidden, collapsed or popped out are saved in `UserDefaults` under `experimental.liveWindows.layout` (`LiveWindowsLayout`).
- **Overlays.** A tile's pop-out button moves its picture into its own floating window: an always-on-top, resizable `NSPanel` on every Space, with an **Opacity** slider (30–100 %), zoom, and **Snap Back** (closing it snaps it back too). It doesn't activate LinUI when clicked but takes keys while you interact, so you can type into the app from anywhere. Holding ⌥ alone makes every overlay click-through. Its frame is remembered by AppKit's autosave.
- **Capture.** One `SCStream` per app with `SCContentFilter(desktopIndependentWindow:)`, without the cursor or audio, at the size the picture is shown: the tile's or overlay's size in pixels when it fits, or the whole window at the zoom (never larger than the window at screen scale, at most 2560 px a side). At most 15 frames per second; the picture being interacted with gets 60 until input pauses for 3 seconds. Streams are stopped and released, not paused, when the panel is collapsed or its window closes, when LinUI stops being the active app, when an app is hidden or its tile collapsed, and when the switch is turned off. A popped-out picture follows its overlay instead: it keeps capturing while the overlay is visible, with the panel collapsed or LinUI in the background, and stops while it is covered, minimized or on another Space.
- **Links.** With Live windows on, **Open links in embedded Chrome** (on by default) opens links clicked in LinUI in Google Chrome, in the background, and points the Chrome tile at the window that took the tab. That covers buttons such as Open in Linear and Open on GitHub, `Link` views, and links in Markdown and review comments. Every macOS scene (main window, pull request window, Settings, menu bar popover) installs `LinkOpener` as its `OpenURLAction`, and `LinkRouter` in `LinUICore` decides:
  - Only `http(s)` links go to Chrome. `linui://inbox`, System Settings and `mailto:` links keep their own handler. `linear.app` links open in Chrome too, since LinUI has no in-app page for them.
  - ⌘-click always opens the default browser. ⌥-click opens in the panel even with the setting off.
  - With Live windows off, the setting off, or Chrome not installed, links open in the default browser as before.

  With exact browser input off, Chrome gets the link from `NSWorkspace.open(_:withApplicationAt:configuration:)` with `activates = false`, so LinUI keeps focus. Chrome opens it in a new tab of its last active window, or launches with it, so no AppleScript or Automation permission is needed. LinUI then expands the panel, adds Google Chrome back to the watched apps if it was removed, and watches Chrome's windows for about 10 seconds, in case Chrome is still launching. A new window, or one whose title (its active tab) changed, becomes the tile's picked window. If no window changed, the tile keeps the window it had. When no main window shows the panel, as when the link came from the menu bar popover or Settings, LinUI opens one.
- **Screen Recording.** Needed to see other apps' windows. LinUI doesn't check or ask for it while the switch is off. Turning it on explains why it is needed and offers **Allow Screen Recording…** (macOS's prompt, shown once) and **Open System Settings** (Privacy & Security › Screen & System Audio Recording). If it is denied or revoked later, the panel and the tab show the same explanation and buttons, nothing retries in a loop, and the rest of LinUI works as usual. LinUI checks again when it becomes active.
- **Sandbox and hardened runtime.** LinUI isn't sandboxed (`App/LinUI.entitlements` has no `app-sandbox`): a sandbox would keep it from posting events to another process. `Scripts/codesign-app.sh` doesn't sign with the hardened runtime today. If it is turned on for notarization, Accessibility stays a TCC permission the user grants in System Settings; it needs no entitlement, and the hardened runtime shouldn't be weakened for it. Re-signing with another identity makes macOS ask for Accessibility and Screen Recording again.
- **Code.** `LiveWindowsController`, `LiveWindowsSettings`, `LiveWindowsLayout`, `LiveStreamGeometry`, `LiveTileSplit`, `LiveAppMatcher` and `LiveWindowChooser` are in `LinUICore` and know nothing of ScreenCaptureKit or AppKit, so Linux tests cover the default, the off switch, app matching, window choice, when each tile captures, the layout, the Accessibility flow, the frame rate and the coordinate mapping against fake backends. In `Sources/LinUI`, `ScreenCaptureBackend` is the only code that imports ScreenCaptureKit (linked into the macOS app only), `LiveInputSurface` is the AppKit view over each picture, `LiveInputPoster` posts the events, and `LiveOverlayPanels` owns the overlays.

**Exact browser input (CDP).** Enable this in Experimental settings to send pointer input directly to captured Chrome and Electron pages. Chrome uses a dedicated profile with separate sign-ins. See [setup and macOS verification](docs/live-window-cdp.md).

**Privacy.** Live windows is opt-in and off by default. With it on, LinUI captures only the chosen window of each watched app, and only while it is shown: in the open panel while LinUI is the active app, or in a visible overlay. Frames are drawn and then dropped: they stay in memory on this Mac, are never written to disk and are never sent anywhere. Clicks and keys go only to the window you are interacting with, and only after you allowed Accessibility. Capture stops when the panel is hidden, when LinUI is inactive (overlays excepted), when an app is hidden, and when the switch is off. `App/Info.plist` carries the same note as `NSScreenCaptureUsageDescription`.

## Diff syntax highlighting

`LinUICore/Highlighting` colors diff lines without any GUI code, so Linux tests cover it.

- `SyntaxLanguage.detect(path:)` maps the file name to Swift, TypeScript, JavaScript, Go, Python, Markdown, JSON, or YAML. Any other file is plain text.
- Each language has a line lexer. A lexer returns the state the next line starts in (open block comment, multi-line string, Markdown fence, YAML block scalar). Lines over 2,000 bytes stay plain.
- `DiffHighlighter` lexes the old side (context and deletions) and the new side (context and additions) as two streams. A comment opened on a deleted line does not color the added lines next to it. Each hunk starts from a clean state.
- `HighlightCache` is an actor. It highlights on a detached background task, keeps the 128 most recent files (LRU), and runs one pass for concurrent requests for the same file. The key is a revision string (use `base...head` SHAs) plus the path. If the same key arrives with different lines, the entry is recomputed.
- `HighlightPalette` has a light and a dark set. A test checks that every token color has at least 4.5:1 contrast (WCAG AA) on context, added, and deleted row backgrounds.

In `LinUIFeatures`, `HighlightedDiffView` is a standalone file view that draws the rows in a `LazyVStack`. The pull request diff pane uses the same cache and palette in its own rows, so it can keep line numbers, split view and review threads (see Pull request diff). A row shows plain text until its file's pass finishes, so scrolling never waits for the lexer. A release build highlights a 20,000-line diff in about 0.15 s on the Linux runner.

## iPhone and iPad

The iOS app is the same SwiftUI app. `iOS/project.yml` describes one iOS target, `LinUI-iOS` (iPhone and iPad, iOS 17). It compiles `Sources/LinUI` and links `LinUIFeatures`, `LinUICore`, `LinearAPI` and `GitHubAPI` from the package. The Xcode project is generated and not checked in:

```sh
mise install            # XcodeGen, on a Mac
mise run build-ios      # generate iOS/LinUI.xcodeproj and build for the simulator
open iOS/LinUI.xcodeproj
```

Select your team under Signing & Capabilities to run it on a device. The menu bar popover, Open at Login and the Dock handling are macOS-only (`MacAppSupport.swift`).

- **Layout.** On iPad the inbox has the same three columns as the Mac window. On iPhone, and in narrow iPad multitasking, the split view collapses into a stack that opens on the notification list. Back leads to the per-project inboxes, and tapping a row opens the message and issue. In a stack no row is preselected. When an iPad widens back to columns, the first row opens. The issue's Properties inspector starts closed on iPhone, where it is a sheet.
- **Read, snooze, archive.** Swipe a row right to mark it read or unread. Swipe left to archive it (a full swipe archives) or to pick a snooze time. Long-press a row for the same menu as a right-click on the Mac. The open row has Mark as Read, Snooze and Archive in its navigation bar, and archiving shows the same Undo banner. Tapping a row opens it. Open in Linear is in the long-press menu, because iOS has no double-click.
- **Settings.** iOS has no Settings window, so the gear in the sidebar footer opens the General, Notifications and Accounts pages in a sheet. Sign Out is under Accounts.
- **Background refresh.** `AppInbox` starts at launch on iOS too, so polling runs while the app is open, on the fast interval while it is on screen. When the app moves to the background it asks iOS for a `BGAppRefreshTask` (`com.pmdroid.linui.inbox-refresh`). It asks for no sooner than the background poll interval from Settings, at least 15 minutes, and never inside a rate-limit backoff. When the task runs, `AppInbox.refreshInBackground()` waits up to 10 seconds for the saved sign-in and the offline cache to be restored (iOS may have launched the app just for the task). Then it polls once through the same scheduler (`PollScheduler.pollNow()`), or waits for a poll already running. The poll updates the rows, the SwiftData cache and the local notifications, then the next refresh is requested. iOS decides when the task runs, and skips it in Low Power Mode, with Background App Refresh off, and on the simulator. The Keychain items use `AfterFirstUnlockThisDeviceOnly`, so a refresh works while the phone is locked.
- **Links.** `iOS/Info.plist` registers `linui://`, so a notification banner opens its row through the scene's `onOpenURL`, as on the Mac.
- **Sign-in.** The same welcome screen and `WebAuthenticationSession` flow as on the Mac (see Signing in). The localhost listener runs while the sign-in sheet is open, so the development redirect works on the simulator.

## Pull request diff

The issue's **Review** tab shows the linked pull request's diff inline in the detail column: the files, the highlighted diff, review threads, drafts and the submit bar, with no window or sheet. Choosing the tab scrolls its tab bar to the top, and the pane takes the rest of the column; the diff scrolls inside it. An issue with several linked pull requests shows a switcher above the pane, one pull request at a time. It opens on the first one still open or in draft. A linked pull request whose repository LinUI can't tell shows its card and a note instead. The review pane of a **Reviews** row embeds the same pane under the pull request's header and linked issues. The pane also writes reviews (see Submitting reviews).

- **Guide and Diff.** The pane has two tabs, **Guide** and **Diff**, and a **Grouped** / **By file** control next to them. The Guide tab tells the change as ordered, collapsible groups (core, supporting, tests, config, generated): an overview, then each group's title, explanation, risk notes and its hunks inline, with review threads, drafts and the comment button as in the Diff. Core starts open; tests and generated files start collapsed. Clicking a group's title or a hunk's header opens it, scrolls to it and highlights its hunks. **Grouped** orders the Diff tab's file list and diff by the same sections; **By file** keeps the pull request's order. The Guide is saved per push and shared with the inbox rows' one-line summaries, so reopening the issue or restarting LinUI doesn't ask the agent again. With the agent off, or its privacy note not acknowledged, the Guide tab says so and offers the same opt-in as Settings › Agent, and nothing is sent; a Guide already saved for the current push still shows. After a push the previous Guide stays readable, marked out of date with the commit it describes, and **Regenerate** makes one for the new head; a failed regeneration keeps the previous Guide. Large pull requests are guided in parts and merged, with progress ("Part 3 of 6 · Tests…") while the agent writes. Details in [docs/guided-review.md](docs/guided-review.md#the-guide-tab).
- **Inline layout.** The pane's own bar holds Guide | Diff, Grouped | By file, the **Unified** / **Split** picker, Reload, Open on GitHub and, on macOS, **Open in Window**, which opens the same review in a window of its own (900×560 minimum, like before). In a column at least 760 points wide the file list is a fixed column beside the diff. In a narrower one (iPhone, a narrow Mac window, or the inspector open) the file list is behind a **Files** button, a popover on the Mac and iPad and a sheet on iPhone. Choosing a file closes it.

- **Resolving the PR.** Linear stores a linked PR as an attachment with the URL `https://github.com/{owner}/{repo}/pull/{number}`. `PullRequestRef(linked:)` reads owner, repo and number from that URL, or from the attachment's `repository` metadata and number when the URL has another shape.
- **Loading.** `PullRequestDiffClient` reads `GET /repos/{o}/{r}/pulls/{n}` first, so a missing or forbidden repository fails after one request. Then it loads `/files`, `/comments` (inline review comments) and `/reviews` in parallel, 100 per page, following `Link: rel="next"` up to GitHub's 3,000-file cap. Requests go through `GitHubAuthorizedTransport`, like the Reviews bucket, so they carry the connected account's token and refresh it.
- **Parsing.** `PatchParser` turns each file's `patch` into hunks with base and head line numbers. It handles `\ No newline at end of file`, CRLF line endings and missing hunk counts. A file without a patch is shown as renamed without changes, binary or empty, or too large for the API, based on its status and line counts.
- **Threads.** Replies are grouped under their first comment. A thread is placed under the line its `side` (`LEFT` = base, `RIGHT` = head) and `line` point to, in both layouts. Whole-file comments and comments on lines the patch doesn't show sit at the top of the file. Outdated comments (`line: null`) sit behind a disclosure at the end of the file.
- **Layout.** Choose **Unified** or **Split** in the pane's bar (the toolbar in a pull request window). The choice is remembered. In split view, each run of deletions is paired line by line with the additions that follow it.
- **Syntax colors.** Diff lines are colored with the diff syntax highlighter (see Diff syntax highlighting), in both layouts. Each file's parsed lines go to the shared `HighlightCache` as `PatchHighlightSource` (hunk headers and lines in patch order). The cache key is the pull request's `base...head` SHAs plus the path. A file is highlighted when its header comes on screen and it is expanded, so viewed (collapsed) files cost nothing. Rows show plain text until the pass finishes and then look up their colors by line ID. Threads stay as rows under their lines, so highlighting doesn't move them. Split view colors the left side from the base-file stream and the right side from the head-file stream.
- **Big pull requests.** Patches are parsed and laid out off the main thread. The diff is one lazy stack where every line and thread is its own row, and the file list is a `List`, so only the rows on screen are built. A test builds 3,000 files of 120 lines each.
- **Viewed.** The checkbox next to each file is stored on this device (`UserDefaults`, keys `account.github.viewedFiles.*`, cleared on sign-out). It is keyed by the file's blob SHA, so a file that changes after you viewed it is unchecked again, as on GitHub. Viewed files collapse to their header.
- **Errors.** Without a GitHub account the pane shows the connect prompt and loads once you connect. A 401 after the token refresh asks you to connect again. 404, and 403 without a rate limit, mean the account can't read the repository, and the pane explains what access the GitHub App needs. A 403 with `X-GitHub-SSO` offers the SAML authorization link. A rate limit shows when to retry.
- **Open guided review in Linear.** A secondary action: opens the pull request at `https://linear.review/{owner}/{repo}/pull/{n}`, Linear's link into Linear Diffs. Linear has no public API for its guides, so LinUI makes its own (see [docs/guided-review-spike.md](docs/guided-review-spike.md)). **Open in Linear** opens the issue and **Open on GitHub** opens the pull request.

In the sample workspace, ARC-482 links the fictional `northwind/atlas-sync#1287`, which loads from `SamplePullRequest` without network or a GitHub account: 60 files, including a rename, a binary file, a test and a patch too large for the API, plus review threads on both sides. Its Guide tab shows `SampleGuide`, a fixture Guide, without an agent. The other sample pull requests have no diff.

## Submitting reviews

The bar under the diff holds the review: a summary field, the pending count, and **Comment**, **Request changes** and **Approve**. It says "Submits to GitHub · syncs to Linear": LinUI writes only to GitHub, and Linear's GitHub integration shows the review in Linear's Reviews view. A pull request window keeps **Open in Linear** in its toolbar; inline, the issue is already open.

- **Inline comments.** Hover a diff line and click its **+** (always visible on iOS) to open an editor under the line. **Add review comment** keeps it as a pending draft; nothing is sent yet. Drafts can be edited or deleted in place.
- **Line and side.** `PatchLine.commentAnchor(in:)` maps the click to GitHub's `line` and `side`. In the unified view an added or context line comments on the head version (`RIGHT`, new line number) and a deleted line on the base (`LEFT`, old line number). In the split view the half decides: the left half is `LEFT` with the old line number, the right half `RIGHT` with the new one, so a context line can be commented on either side. Tests check both layouts.
- **Replies.** Every thread has **Reply…**. A reply is a pending draft too, shown in the thread.
- **Drafts survive restarts.** The summary, comments and replies are saved on every change in `UserDefaults` (`account.github.reviewDrafts.<owner>/<repo>#<n>`), until they are submitted or discarded with **Discard…**. Like the viewed marks, they are cleared when you sign out of Linear.
- **Submitting.** `PullRequestReviewComposer` first reads the pull request's head commit. If commits were pushed since the diff loaded, nothing is sent. Then each reply goes to `POST /repos/{o}/{r}/pulls/{n}/comments/{id}/replies`, because the reviews endpoint can't reply to a thread. Last, `POST /repos/{o}/{r}/pulls/{n}/reviews` sends `event`, `body`, `commit_id` (the loaded head) and `comments[{ path, line, side, body }]`. **Comment** with only replies posts just the replies. Each step that succeeds removes its drafts, and the pane reloads to show the submitted review.
- **Errors keep the drafts.** A failure stops the submit and keeps every draft not yet sent, with the reason under the summary: new commits or a comment on a line GitHub can't place (422 "must be part of the diff"), no permission (403/404; the GitHub App needs **Pull requests: Read and write**, and GitHub's `X-Accepted-GitHub-Permissions` is shown), approving your own pull request, SSO, rate limits, an expired sign-in, or no network. Before sending, LinUI checks that Request changes has a summary and that every comment is on a line in the current diff. Comments whose line left the diff after a reload are listed in the bar to copy or delete. Approve and Request changes are disabled on your own pull request.

In the sample workspace, `SampleReviewSubmitter` accepts the review without sending anything.

## Continuous integration

GitHub Actions runs on `macos-26` with Xcode 26.6. The **Lint, build, and test** job installs SwiftLint and SwiftFormat through mise, then runs `lint`, `format-check`, the codegen drift check, `build`, and `test`. The **Build iOS app** job installs XcodeGen through mise and runs `build-ios`, which builds the iOS app for the simulator without code signing.

## License

MIT. See [LICENSE](LICENSE).
