# GitHub sign-in for the review pane

Linear's diff and review UI has no public API, so LinUI reads pull requests from GitHub. This page records how LinUI signs in to GitHub (PAS-3028), why, and how to set it up.

## Decision

LinUI signs in with a **GitHub App user access token, obtained through the OAuth device flow**.

- The app sends only its client ID. GitHub doesn't require a client secret for the device flow, or for refreshing a token that came from it, so nothing secret ships in the binary.
- The token can do only what both the GitHub App and the user can do, and only in repositories where the app is installed.
- With token expiration on (GitHub's default for new apps), the access token lasts 8 hours and the single-use refresh token lasts 6 months. LinUI refreshes the access token shortly before it expires.
- The token and the GitHub account (login, name, avatar) are one entry (service `com.pmdroid.linui.github-oauth`, account `github`) in LinUI's combined Keychain item, next to the Linear tokens. Signing out of one leaves the other alone. README › Keychain describes where the item lives (the data protection keychain in builds signed with the team's profile), the one read per launch, and the migration from the old per-service items.
- GitHub is optional. Without it, the inbox and issue detail work as before, and an issue's Review tab (enabled when the issue has linked pull requests) shows a Connect GitHub prompt under them.

## Options compared

| | GitHub App + device flow (chosen) | OAuth App + device flow | Fine-grained PAT |
| --- | --- | --- | --- |
| Access granted | Only the permissions the app asks for: Pull requests, Contents (read), Metadata | Classic `repo` scope: read **and write** to every private repo and its code | The permissions the user picks |
| Accounts covered | Every org and user account where the app is installed, with one sign-in | Every org that allows the app | **One** resource owner per token. A second org needs a second token |
| Org gate | An org owner installs the app, or approves a member's request | OAuth App access restrictions are on by default for new orgs, so an owner has to approve the app | Orgs can block fine-grained PATs or require approval. A pending token reads only public resources |
| Sign-in UX | Enter an 8-character code on github.com | Same | Create the token on github.com, choose repos and permissions, paste it into LinUI |
| Lifetime | 8 h access, 6-month refresh, renewed by LinUI | No expiry | Expires on the user's schedule, which org policy can cap. The user replaces it by hand |
| Secret in the app | None | None | None (the user holds the token) |

The OAuth App was rejected because `repo` is the narrowest scope that can read private pull requests, and it grants full write access to code. It also needs org approval by default, so it has the same setup step as a GitHub App with none of the narrower permissions.

The fine-grained PAT was rejected as the main path. A token covers one resource owner, so reviewing across two orgs means managing two tokens. Org approval is often required, and the user has to rotate the token by hand. It stays a possible fallback for an org that refuses to install the app.

## Org policies checked

The issue asked whether the orgs involved restrict PATs or require SAML SSO or IP allow lists. Here is what applies to the chosen method:

- **PAT restrictions** don't affect a GitHub App user token.
- **SAML SSO**: a GitHub App user token reaches an SSO org's resources only while the user has an active SAML session for that org. When it doesn't, the API answers 403 with an `X-GitHub-SSO` header. The user starts a SAML session for the org on github.com, then retries, or connects again if access still fails.
- **IP allow lists** apply to every method: PATs, OAuth App tokens and GitHub App user tokens. An app's own allow list can be inherited by an org, but GitHub notes this does not let a user through from that IP. A desktop client calls the API from the user's network, so that network has to be on the org's list. No auth choice avoids this.
- **OAuth App access restrictions** don't apply to GitHub Apps. Installation is the equivalent gate.

What was verified on 2026-12-01: `pmdroid` is a personal account, not an org, so no org policy applies to `pmdroid/linui`. Other orgs' policy settings are visible only to their owners. Before relying on LinUI there, an owner should install the app and confirm with `Scripts/github-access-check.sh` (below) whether SSO or an IP allow list applies.

## Setting up the GitHub App

A maintainer does this once. The client ID is not a secret, but keep real IDs out of git, as with the Linear client ID.

1. Go to GitHub › Settings › Developer settings › GitHub Apps › New GitHub App (or the org's equivalent).
2. Homepage URL: the repo URL. A callback URL isn't needed for the device flow.
3. Check **Enable Device Flow**. Leave **Expire user authorization tokens** on.
4. Uncheck **Webhook › Active**.
5. Repository permissions:
   - **Pull requests: Read and write.** Reading needs only Read. Write is for submitting reviews (PAS-3032). Asking for it now avoids every installation having to approve a permission change later.
   - **Contents: Read**, for file contents around a diff hunk.
   - **Metadata: Read** (mandatory).
   - **Checks: Read**, for the CI badge in the pull request header (PAS-3080). Optional: without it the check-runs request gets a 403 and the badge is left out.
6. Where can this app be installed: **Any account**, so other orgs can install it.
7. Copy the **Client ID** (`Iv23…`) into `Config/oauth.json` as `githubClientID`. `Scripts/build.sh` copies that file into `LinUI.app`. Without it, Connect GitHub stays disabled and says why.
8. Install the app on each org or user account that owns repos you review. In an org you don't own, the install page sends a request to the org owners.

## In the app

- **Review tab › Connect GitHub** (in the issue detail) shows an 8-character code and a button that opens `https://github.com/login/device`, where the user enters it. LinUI polls at the interval GitHub asks for, until the code is entered, declined or expired (15 minutes).
- **Settings › Accounts › GitHub** shows the connected account and **Sign Out…**. Sign Out deletes the GitHub Keychain item and leaves the Linear sign-in alone. LinUI can't revoke the grant itself, because GitHub's revoke endpoints need the client secret, and `POST /credentials/revoke` is meant for leaked tokens and notifies the owner. To revoke, use github.com › Settings › Applications › [Authorized GitHub Apps](https://github.com/settings/apps/authorizations).
- If GitHub refuses the refresh token, or a non-expiring token gets a 401, the session ends and the Review tab asks the user to connect again. A network error or 5xx during refresh keeps the token. GitHub refresh tokens are single-use with no documented replay window, so a refresh whose response is lost ends in a new sign-in.

## Checking access to a repo

`Scripts/github-access-check.sh` signs in through the same device flow, then reads one pull request's metadata, files, review comments and reviews:

```sh
GITHUB_CLIENT_ID=Iv23... Scripts/github-access-check.sh https://github.com/OWNER/REPO/pull/123
```

It prints `ok` or `FAIL` per endpoint and exits non-zero on any failure. Set `GITHUB_TOKEN` instead of `GITHUB_CLIENT_ID` to test a token you already have. The token is never printed.

## Troubleshooting

| Symptom | Cause |
| --- | --- |
| `404` on the pull request | The app isn't installed on that repo's owner, or the user can't see the repo |
| `403` with `X-GitHub-SSO` | No active SAML session for the org. Sign in to the org on github.com |
| `403` mentioning an IP allow list | The current network isn't on the org's allow list |
| `403` with `X-Accepted-GitHub-Permissions` | The app lacks that permission. Update the app's permissions, then accept the change in each installation |
| `device_flow_disabled` | Enable Device Flow in the app's settings |
| `incorrect_client_credentials` | `githubClientID` is wrong, or is the app ID instead of the client ID |

## Sources

- [Generating a user access token for a GitHub App](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-a-user-access-token-for-a-github-app) (device flow, errors, repository access)
- [Refreshing user access tokens](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/refreshing-user-access-tokens) (no client secret for device-flow tokens, 8 h and 6 month lifetimes)
- [Permissions required for GitHub Apps](https://docs.github.com/en/rest/authentication/permissions-required-for-github-apps) (Pull requests read covers PR, files, review comments and reviews)
- [Managing your personal access tokens](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens) (fine-grained PAT: single resource owner, org approval)
- [About OAuth App access restrictions](https://docs.github.com/en/organizations/managing-oauth-access-to-your-organizations-data/about-oauth-app-access-restrictions) (on by default for new orgs)
- [Managing allowed IP addresses for your organization](https://docs.github.com/en/enterprise-cloud@latest/organizations/keeping-your-organization-secure/managing-security-settings-for-your-organization/managing-allowed-ip-addresses-for-your-organization)
- [Revoke a list of credentials](https://docs.github.com/en/rest/credentials/revoke)
