# LinUI

LinUI is a native macOS client for [Linear](https://linear.app). It sorts your inbox into one list per project, opens the full issue, and reviews the linked GitHub pull request from the same window.

Sign-in uses OAuth 2.0 with PKCE. The review pane is built on GitHub's API, because Linear's review UI has no public diff or review API. macOS is the first target. The SwiftUI feature module stays free of AppKit so an iOS target can be added later.

This repository is the project skeleton. Inbox sync, Keychain token storage, and review submission arrive as later issues.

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

The Linear client ID of the LinUI OAuth app lives in `LinearOAuthApp.clientID` (`Sources/LinearAPI/OAuth.swift`). A client ID is public. Sign-in uses PKCE, and Linear exchanges a PKCE code without the client secret, so the secret stays in Linear's settings and never goes into the repo or the app. The GitHub client ID is still a placeholder.

To point a local build at your own OAuth apps, copy `Config/oauth.example.json` to `Config/oauth.json`, which git ignores. The example and `OAuthClientConfig.placeholder` use `YOUR_LINEAR_CLIENT_ID` and `YOUR_GITHUB_CLIENT_ID`.

## Sign-in callback

Linear accepts only absolute http(s) redirect URIs, so a custom scheme such as `com.pmdroid.linui://` cannot be registered. The LinUI OAuth app in Linear (Settings → API → OAuth applications, grant type `authorization_code`) lists exactly these two redirect URIs:

| Build | Redirect URI | Defined in |
| --- | --- | --- |
| Release | `https://linui.example.com/linear/callback` | `LinearRedirect.production` |
| Development | `http://localhost:8787/oauth/callback` | `LinearRedirect.development` |

Linear compares the `redirect_uri` the app sends with this list character for character. `CallbackSiteTests` check that the configs send these values.

`Site/` is the static site served on the callback host:

- `linear/callback.html` is the release redirect target. On macOS 14.4 and later, `ASWebAuthenticationSession` captures the https redirect before the page loads. If the page does load (for example in an external browser), `callback.js` forwards `code`, `state`, `error`, and `error_description` to `com.pmdroid.linui://oauth/callback`, the URL scheme registered in `App/Info.plist`. It also removes the code from the address bar.
- `.well-known/apple-app-site-association` lists `<TeamID>.com.pmdroid.linui` under `webcredentials`. This proves to macOS that the app may receive https callbacks for the host. `App/LinUI.entitlements` holds the matching `webcredentials:<host>` associated domain. Associated domains need a build signed with a provisioning profile for that team. `Scripts/build.sh` does not sign the bundle yet, so local builds return through the development URI.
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

To change the Apple team or bundle ID, update `AppIdentity` in the same Swift file, `App/Info.plist`, and the app ID in `Site/.well-known/apple-app-site-association`. The tests fail until all three agree.

## Tasks

| Task | Command | What it does |
| --- | --- | --- |
| Build | `mise run build` | Builds the Swift package. On macOS, also writes `build/LinUI.app`. |
| Test | `mise run test` | Runs the Swift Testing suite. |
| Lint | `mise run lint` | Runs SwiftLint in strict mode. |
| Format | `mise run format` | Rewrites Swift sources with SwiftFormat. |
| Format check | `mise run format-check` | Fails when sources differ from SwiftFormat. |
| Site check | `mise run site-check` | Compares the deployed callback site with `Site/`. |

Open `Package.swift` in Xcode and run the **LinUI** scheme, or on macOS run `mise run build` and open `build/LinUI.app`. The window is a placeholder three-pane inbox filled with the fictional Northwind workspace.

## Project structure

```
Package.swift                 Swift package: libraries, tests, and the macOS app
Sources/LinUICore             Inbox models, bucket grouping, sample workspace
Sources/LinearAPI             OAuth + PKCE, GraphQL inbox and issue decoders
Sources/GitHubAPI             Pull request URL parsing and file JSON
Sources/LinUIFeatures         SwiftUI sidebar, notification list, and issue detail
Sources/LinUI                 macOS app entry point
App/Info.plist                Bundle metadata for LinUI.app
App/LinUI.entitlements        Associated domain for the https sign-in callback
Config/oauth.example.json     Placeholder OAuth client IDs for local overrides
Site                          Static OAuth callback page and apple-app-site-association
Scripts/build.sh              Package build and macOS app bundle
Scripts/check-callback-site.sh  Compares the deployed callback site with Site/
Tests                         Swift Testing suites for models, decoders, and PKCE
```

`LinUICore`, `LinearAPI`, and `GitHubAPI` depend only on Foundation (and swift-crypto for the PKCE hash). They build and test without a GUI. `LinUIFeatures` is the shared SwiftUI layer. An iOS app can depend on it later and add its own entry point next to `Sources/LinUI`.

Inbox rows are grouped client-side:

- an issue goes to its project, or to **No project**
- a project update goes to that project
- a pull-request notification goes to **Reviews**
- document, initiative, system, and unknown rows go to **Other**

## Continuous integration

GitHub Actions runs on `macos-26` with Xcode 26.6. The workflow installs SwiftLint and SwiftFormat through mise, then runs `lint`, `format-check`, `build`, and `test`.

## License

MIT. See [LICENSE](LICENSE).
