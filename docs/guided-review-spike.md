# Guided review spike

PAS-3071, 2026-12-01. Can LinUI load a Linear guided review (the Guide tab in Linear Diffs) through the private `client-api.linear.app/sync/batch` API, using only the OAuth token it already has for `api.linear.app/graphql`?

**Decision: no-go.** LinUI ships an "Open guided review in Linear" button that opens `https://linear.review/{owner}/{repo}/pull/{n}`. The Guide stays in Linear's own UI.

> **Risk.** `client-api.linear.app/sync/batch` is Linear's private sync API for its own web and desktop clients. It is undocumented, has no stability promise, and can change shape, move or start rejecting third-party clients at any time without notice. Nothing in LinUI calls it. Any later attempt to use it must sit behind a hidden experimental flag and fail closed to the deep link below.

## How this was checked

No Linear OAuth token was available where the spike ran. The project notes already record that agents have none. So the evidence is of three kinds, and none of it is an authenticated call:

- **Live, unauthenticated.** Requests to `client-api.linear.app` and `api.linear.app` with no token and with made-up bearer tokens. Introspection of the public GraphQL schema, which Linear answers without a token.
- **Web client.** Linear's web app JavaScript as served to any visitor from `static.linear.app/client/assets/` on 2026-12-01. The code is minified, so field names are exact but shapes are inferred from how the code reads them. No session, cookie or HAR was used, and nothing from it is in this repo.
- **Schema.** The public schema pinned in `Scripts/codegen.sh`, commit `31f4dd9`.

`Scripts/guided-review-spike.sh` runs the authenticated check. It needs a person with a real OAuth token. See [Settling the auth question](#settling-the-auth-question).

## 1. Auth

**Unverified with a real OAuth token, and the web client gives no sign that OAuth is accepted.**

What the endpoint does without valid credentials:

| Request | Result |
| --- | --- |
| `POST /sync/batch`, no `Authorization` | 401, `AUTHENTICATION_ERROR` |
| `POST /sync/batch`, `Authorization: Bearer lin_oauth_<fake>` | 401, same body |
| `POST /sync/batch`, `Authorization: lin_api_<fake>` | 401, same body |
| `GET /sync/bootstrap?type=full`, with and without a fake bearer | 401, same body |
| `GET /sync/batch` | 404 |
| `POST https://api.linear.app/graphql`, fake bearer | 401, `AUTHENTICATION_ERROR` |

The public GraphQL endpoint answers a bad bearer token with the same 401 as no token at all, so these results can't tell "OAuth tokens are rejected here" apart from "this token is invalid". Only a real token can.

How the web client authenticates its sync requests:

- The HTTP client is created with `credentials: "include"`, so the browser sends Linear's session cookie with every request.
- It adds an `authorization` header only when the signed-in user account carries an `authenticationToken`. That token comes from Linear's own login flow and its user-account store. It is a session credential, not an OAuth access token, and nothing in the client mints one from OAuth.

The headers from the issue:

| Header | What the web client sends | Can LinUI derive it? |
| --- | --- | --- |
| `linear-client-id` | A random string the browser makes once and keeps in `localStorage` | Yes, any random value. Whether the server checks it is unknown. |
| `linear-client-version` | The web app's build revision | No real value. LinUI could only send a made-up one. |
| `user` | The user ID | Yes, `viewer { id }` |
| `organization` | The organization ID | Yes, `viewer { organization { id } }` |
| `useraccount` | The user account ID, one level above per-workspace users | **No.** The public schema has no `UserAccount` type and no field that returns this ID (introspection, 2026-12-01). |

The body's IDs:

- `clientDatabaseId` is made by the client. The web app generates an ID when it creates its local IndexedDB database. There is no handshake to obtain it.
- `firstSyncId` is the last sync ID the client has seen, which the web app learns from `/sync/bootstrap` and the sync socket. LinUI has never bootstrapped, so it can only send `0`. Whether the server accepts that is unknown.
- `/sync/bootstrap` returns the same 401 as `/sync/batch` without credentials, so it gives no way around the auth question.

## 2. Guide payload

**Yes, the guide lives on `PullRequestDetails.storyData`.** This comes from the web client's model definitions and the code that renders the Guide tab.

`PullRequestDetails` is a sync model keyed by `pullRequestId`. Its fields are `pullRequest`, `storyData`, `aiAnalysis` and `extensions`. When the `diffsDetailsEntity` flag isn't `primary`, the client reads the same `storyData` from the `PullRequest` model instead.

Inferred shape of `storyData`:

```text
storyData
  ...v1 guide fields              the "file guide": version, headSha, baseSha, chapters, sections
  guideV2                         a second guide format behind the diffsGuideV2 flags
  recentChanges[]                 one entry per earlier base commit
    baseSha
    fileGuide                     a v1 guide for that base
    guideV2

guide (v1 and v2 read the same way)
  version
  headSha, baseSha                the commits the guide was written for. The client hides a stale guide.
  startedAt                       set while the guide is still being generated
  chapters[]                      { title }
  sections[]
    title
    overview                      explanation text
    synthetic                     true for sections the client adds itself
    chapter                       index into chapters
    links[]                       { filePath, ... } files the section points at
    blocks[]                      hunk references
      id, filePath
      headLines, baseLines        line ranges on each side. Neither set means the whole file.
      minor
    widgets[]                     generated extras, with a per-widget generation state
```

So the payload has what a Guide needs: section titles, explanations and file and hunk references. Three things make it less useful than it looks:

- **Guides are made on demand.** The client starts generation with `pullRequestRunTour` and retries widgets with `pullRequestRetryGuideWidget`. Both are internal mutations and neither is in the public schema. A PR whose Guide nobody opened in Linear may have `storyData` empty, and LinUI must not trigger generation, because this spike is read-only.
- **The shape has two versions in flight.** v1 and `guideV2` coexist behind feature flags, so the shape is moving.
- **Line ranges point at Linear's own diff.** `headLines` and `baseLines` refer to the revision Linear rendered, which LinUI would have to match against GitHub's patch.

## 3. ID mapping

**No public way from a GitHub PR or an issue attachment to the Linear `PullRequest` uuid.**

- The public schema still has no `PullRequest`, `PullRequestDetails`, `Diff` or `Guide` type, and no query or mutation with `pull`, `diff`, `guide`, `tour` or `review` in its name (live introspection of `Query` and `Mutation`, 2026-12-01).
- `PullRequestNotification.pullRequestId` is the only public field that names a Linear pull request. It is very likely the same uuid `sync/batch` wants, but that is unverified, and it only exists for PRs that sent the viewer a notification. Issue attachments don't have it.
- `Attachment` has `url`, `sourceType` and an untyped `metadata`. Whether GitHub PR attachments carry the Linear PR uuid in `metadata` is unverified. [api-findings.md](api-findings.md) already lists the metadata keys as open. `attachmentsForURL(url:)` exists but returns attachments, not pull requests.
- The web client doesn't map either. It finds a PR by repository and number in its local synced store, which it filled through the sync bootstrap. That brings back the auth problem from question 1.

## Why no-go

Each of these is enough on its own:

1. The only auth the web client uses for the sync API is Linear's browser session. The rules forbid that, and there's no evidence the endpoint takes an OAuth token.
2. `useraccount` can't be derived from public data, and `linear-client-version` and `firstSyncId` would be made up.
3. Going from a GitHub PR or an issue attachment to the PR uuid needs the same private sync data.
4. Even with all three, the Guide often doesn't exist until someone opens it in Linear, and creating it is a write.

## What shipped

`PullRequestKey.linearReviewURL` (LinUICore) builds `https://linear.review/{owner}/{repo}/pull/{number}`, Linear's documented link for opening a GitHub PR in Linear Diffs. The review pane (`PullRequestDiffPane`) shows an "Open guided review in Linear" button:

- in the inline bar above the diff in the issue's Review tab and the Reviews pane, as an icon next to Open on GitHub
- in the pull request window's toolbar
- among the actions when the diff fails to load

The existing "Open in Linear" button still opens the linked issue. Its tooltip no longer claims that's where Guided Reviews live.

The optional `linear://` desktop form is left out. The spike found no documented `linear://` equivalent of a `linear.review` link, and the web client treats `linear.review` as a host of its own rather than a `linear.app` path. LinUI opens the https link and lets the system pick the handler.

Nothing calls `client-api.linear.app` from the app, so there is no experimental flag to hide.

## Settling the auth question

`Scripts/guided-review-spike.sh` makes the authenticated check that this spike couldn't:

```sh
LINEAR_ACCESS_TOKEN=<LinUI's OAuth access token> Scripts/guided-review-spike.sh
# optional: PULL_REQUEST_ID=<Linear PullRequest uuid>
```

It reads `viewer` and the newest `PullRequestNotification.pullRequestId` from public GraphQL, then sends three read-only `sync/batch` requests with the body from the issue. The first has only `Authorization: Bearer`. The second adds the client, user and organization headers. The third sends the token without `Bearer`. It prints HTTP statuses, error codes, model names and `storyData` field names. It keeps raw responses in a temporary directory, deletes them on exit, and never sends cookies.

If any variant returns 200 with a `PullRequestDetails` whose `storyData` has sections, questions 1 and 2 flip to yes. Question 3 still needs a public path to the uuid for issue attachments, and the risks above still apply. Reopen the decision then. Until that happens, the deep link is the supported path.

## Design notes if it ever becomes a go

Kept short, because the decision is no-go:

- Put the client in LinearAPI behind an off-by-default experimental setting, reusing `AuthorizedTransport`. Fail closed: any non-200, unknown model or unknown `storyData` version shows the deep link.
- Decode only `sections[].title`, `overview` and `blocks[].filePath/headLines/baseLines`. Treat every other field as optional.
- In the issue Review tab (PAS-3065), add a Guide list beside the file list. Selecting a section scrolls `PullRequestDiffList` to its first block. Hide the Guide when its `headSha` doesn't match GitHub's head commit.
