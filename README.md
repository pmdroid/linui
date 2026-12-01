# LinUI

LinUI is a native macOS client for [Linear](https://linear.app). It sorts your inbox into one list per project, opens the full issue, and reviews the linked GitHub pull request from the same window.

Sign-in uses OAuth 2.0 with PKCE. The review pane is built on GitHub's API, because Linear's review UI has no public diff or review API. macOS is the first target. The SwiftUI feature module stays free of AppKit so an iOS target can be added later.

This repository is the project skeleton. Sign-in, inbox sync, and review submission arrive as later issues.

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
- **Sign Out** (app menu) posts the refresh token to `https://api.linear.app/oauth/revoke`, which revokes the whole grant, then deletes the item. Offline, the item is still deleted and the welcome screen says the revoke did not reach Linear.

Tokens are not written to `UserDefaults`, logs, or files. HTTP goes through an ephemeral `URLSession` with no URL cache, and `OAuthTokens` prints and dumps without its token values.

The data protection keychain needs a code-signed app with a team ID. An unsigned or ad-hoc build gets `errSecMissingEntitlement` (-34018) and stays on the welcome screen.

## Project structure

```
Package.swift                 Swift package: libraries, tests, and the macOS app
Sources/LinUICore             Inbox models, bucket grouping, sample workspace
Sources/LinearAPI             OAuth + PKCE, token store and Keychain item, GraphQL decoders
Sources/GitHubAPI             Pull request URL parsing and file JSON
Sources/LinUIFeatures         SwiftUI welcome screen, sidebar, notification list, issue detail
Sources/LinUI                 macOS app entry point
App/Info.plist                Bundle metadata for LinUI.app
Config/oauth.example.json     Placeholder OAuth client IDs
Scripts/build.sh              Package build and macOS app bundle
Tests                         Swift Testing suites for models, decoders, PKCE, and tokens
```

`LinUICore`, `LinearAPI`, and `GitHubAPI` depend only on Foundation (and swift-crypto for the PKCE hash). The Keychain item is compiled only where the Security framework exists. They build and test without a GUI. `LinUIFeatures` is the shared SwiftUI layer. An iOS app can depend on it later and add its own entry point next to `Sources/LinUI`.

Inbox rows are grouped client-side:

- an issue goes to its project, or to **No project**
- a project update goes to that project
- a pull-request notification goes to **Reviews**
- document, initiative, system, and unknown rows go to **Other**

## Continuous integration

GitHub Actions runs on `macos-26` with Xcode 26.6. The workflow installs SwiftLint and SwiftFormat through mise, then runs `lint`, `format-check`, `build`, and `test`.

## License

MIT. See [LICENSE](LICENSE).
