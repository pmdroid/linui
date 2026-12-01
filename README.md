# LinUI

LinUI is a native macOS client for [Linear](https://linear.app). It sorts your inbox into one list per project, opens the full issue, and reviews the linked GitHub pull request from the same window.

Sign-in uses OAuth 2.0 with PKCE. The review pane is built on GitHub's API, because Linear's review UI has no public diff or review API. macOS is the first target. The SwiftUI feature module stays free of AppKit so an iOS target can be added later.

This repository is the project skeleton. Inbox sync, Keychain token storage, and review submission arrive as later issues.

![CI](https://github.com/pmdroid/linui/actions/workflows/ci.yml/badge.svg)

## Requirements

- macOS 14 or later to run the app
- Xcode 16 or later (Swift 6) on a Mac
- [mise](https://mise.jdx.dev) for SwiftLint, SwiftFormat, the Linux Swift toolchain, and Bun for the optional push relay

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
| Relay test | `mise run relay-test` | Typechecks and tests the optional push relay with Bun. |

Open `Package.swift` in Xcode and run the **LinUI** scheme, or on macOS run `mise run build` and open `build/LinUI.app`. The window is a placeholder three-pane inbox filled with the fictional Northwind workspace.

## Project structure

```
Package.swift                 Swift package: libraries, tests, and the macOS app
Sources/LinUICore             Inbox models, bucket grouping, sample workspace
Sources/LinearAPI             OAuth + PKCE, GraphQL inbox and issue decoders
Sources/GitHubAPI             Pull request URL parsing and file JSON
Sources/PushRelay             Client for the optional push relay
Sources/LinUIFeatures         SwiftUI sidebar, notification list, and issue detail
Sources/LinUI                 macOS app entry point
App/Info.plist                Bundle metadata for LinUI.app
Config/oauth.example.json     Placeholder OAuth client IDs
Scripts/build.sh              Package build and macOS app bundle
Tests                         Swift Testing suites for models, decoders, PKCE, and the relay client
relay/                        Optional APNs push relay server (Bun + TypeScript)
```

`LinUICore`, `LinearAPI`, `GitHubAPI`, and `PushRelay` depend only on Foundation (and swift-crypto for the PKCE hash). They build and test without a GUI. `LinUIFeatures` is the shared SwiftUI layer. An iOS app can depend on it later and add its own entry point next to `Sources/LinUI`.

Inbox rows are grouped client-side:

- an issue goes to its project, or to **No project**
- a project update goes to that project
- a pull-request notification goes to **Reviews**
- document, initiative, system, and unknown rows go to **Other**

## Push relay (optional)

Linear has no webhook for a user's inbox, so iOS push needs a server that holds a read-only Linear grant and polls. `relay/` is that server: one Bun process and a SQLite file. It sends a push within about 32 seconds of a new notification. It seals tokens with AES-256-GCM, and sign-out revokes its grant and deletes everything it stored. The app does not need it. Without a configured relay, LinUI polls Linear itself and nothing changes. See [relay/README.md](relay/README.md) and [relay/THREAT_MODEL.md](relay/THREAT_MODEL.md).

## Continuous integration

GitHub Actions runs on `macos-26` with Xcode 26.6. The workflow installs SwiftLint and SwiftFormat through mise, then runs `lint`, `format-check`, `build`, and `test`. A second job on Ubuntu typechecks and tests `relay/` with Bun.

## License

MIT. See [LICENSE](LICENSE).
