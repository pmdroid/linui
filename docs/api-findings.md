# Linear API findings

Spike for PAS-3016. This file records what has been checked about the Linear API that LinUI depends on, how it was checked, and what is still open.

There are four kinds of evidence:

- **Schema**: GraphQL validation with graphql-js 16 against Linear's published schema, [`packages/sdk/src/schema.graphql`](https://github.com/linear/linear/blob/31f4dd9db7020b6c6a472b7cdf58be900115a02d/packages/sdk/src/schema.graphql) at commit `31f4dd9` (2026-11-25). `Scripts/codegen.sh` pins the same commit and SHA-256, and Linear's `master` on 2026-12-01 has the same `Notification` interface.
- **Docs**: Linear's developer docs, [OAuth 2.0 authentication](https://linear.app/developers/oauth-2-0-authentication) and [Rate limiting](https://linear.app/developers/rate-limiting), read on 2026-12-01.
- **Mock**: `Scripts/api-spike.sh` run end to end against [finear](https://github.com/pmdroid/finear), a local Linear-compatible server, on 2026-12-01. This shows the script works and what a Linear-shaped server returns. It is not evidence about Linear itself.
- **Live**: responses from `api.linear.app`. So far the only live calls were unauthenticated, because no Linear OAuth token was available where the spike ran. The authenticated checks are scripted (see [Running the live checks](#running-the-live-checks)). The team chose to ship the schema results first and run them later.

## Status of the open items

The plan canvas could not be opened from the spike runner, so this list is the issue's scope.

| Item | Status | Evidence |
| --- | --- | --- |
| `Inbox` query fields exist | Verified (schema), **fixed** | `LinearInboxClient.inboxQuery` selected `url` on `Notification`, which Linear removed on 2026-11-11. Now removed. See [Query fixes](#query-fixes). |
| `IssueDetail` query fields exist | Verified (schema) | `IssueDetailQuery.issue` and `.comments` validate, and so does `GraphQL/Operations/IssueDetail.graphql`. |
| Mutation names and inputs | Verified (schema) | `inboxNotificationUpdate(id, input: { read, snoozedUntilAt })`, `notificationArchive(id)`, `notificationArchiveAll(input:)`, `notificationUnarchive(id)` and the aliased batches validate. |
| Every other document the app sends | Verified (schema) | Viewer, comment create and pull-request link lookup validate. See [Validation run](#validation-run). |
| Notification `category` values | Verified (schema) | A closed enum with 17 values. None of them is `issue`, `project` or `pullRequest`. See [Categories](#categories). |
| Notification `type` strings | **Not verified** | `type` is a free-form `String!`. Needs `api-spike.sh read`. |
| GitHub PR attachment `metadata` keys | **Not verified** | `metadata` is an untyped `JSONObject!`. Needs `api-spike.sh read`. |
| GitHub PR attachments use `sourceType == "github"` | **Not verified** | `sourceType` is a free-form `String`. Filtering on `sourceType: { eq: "github" }` is valid in the schema. Needs `api-spike.sh read`. |
| PR URL format `https://github.com/{owner}/{repo}/pull/{n}` | **Not verified** | `PullRequestLinksQuery` relies on it. Needs `api-spike.sh read`. |
| A PR notification can be mapped to a GitHub URL | **At risk** | `PullRequestNotification` exposes only an opaque `pullRequestId`. No public type or query resolves it. See [Pull request notifications](#pull-request-notifications). |
| Team vs direct review requests | Linear: **no** (live introspection). GitHub: yes | No public Linear field, enum or setting carries it. GitHub's `user-review-requested:@me` and `GET /pulls/{n}/requested_reviewers` do. See [review-requests.md](review-requests.md) (PAS-3046). |
| Inbox mutations need `write` and work with it | **Not verified** | The schema does not encode scopes. Docs say `read` is always granted and `write` covers general writes. Needs `api-spike.sh mutate` with a read-only and a read,write token. |
| Refresh: `expires_in`, rotation | Documented, **not verified live** | See [OAuth tokens](#oauth-tokens). Needs `api-spike.sh refresh`. |
| Rate-limit headers | Documented, **not verified live** | See [Rate limits](#rate-limits). Unauthenticated 401 responses carry no rate-limit headers (live). |

## Query fixes

### `Notification.url` no longer exists

`LinearInboxClient.inboxQuery`, the query the app sends for the inbox, selected `url` on every inbox node:

```
Cannot query field "url" on type "Notification".
```

Linear's schema had `url`, `title`, `subtitle`, `inboxUrl` and a few `actor*` helpers on the `Notification` interface, all marked `[Internal]`. They were removed in linear/linear [`87d638c`](https://github.com/linear/linear/commit/87d638c) (2026-11-11). They were present in `7616467` (2026-11-04). No concrete notification type has `url` either. A GraphQL validation error rejects the whole request, so against the live API the inbox would not have loaded at all.

The fix drops `url` from the query and from `InboxNotificationsDecoder`. The row link already preferred the comment, project update, issue and project URLs, in that order, so it now uses only those. The recorded fixtures `inbox-finear.json` and `inbox-messages.json` lose the node-level `url` to match.

finear pins `@linear/sdk@97.1.0` (linear/linear `6f99687`, 2026-10-08), which still has the field, so the mock accepted the query. The schema there is older than the one codegen pins. Validate against the pinned Linear schema, not only against finear.

### Interface fields need inline fragments

`inboxNotifications` returns `NotificationConnection`, and its nodes are the `Notification` interface. Only the interface's own fields can be selected without a fragment: `id`, `type`, `category`, `readAt`, `snoozedUntilAt`, `unsnoozedAt`, `emailedAt`, `createdAt`, `updatedAt`, `archivedAt`, `actor`, `botActor`, `externalUserActor` and `user`. The plan's flat sketch failed:

```
Cannot query field "comment" on type "Notification". Did you mean to use an inline fragment on "InitiativeNotification", "IssueNotification", or "ProjectNotification"?
Cannot query field "issue" on type "Notification". Did you mean to use an inline fragment on "IssueNotification"?
Cannot query field "project" on type "Notification". Did you mean to use an inline fragment on "ProjectNotification"?
Cannot query field "projectUpdate" on type "Notification". Did you mean to use an inline fragment on "ProjectNotification"?
Cannot query field "pullRequestId" on type "Notification". Did you mean to use an inline fragment on "PullRequestNotification"?
Cannot query field "comment" on type "DocumentNotification". Did you mean "commentId"?
Cannot query field "document" on type "DocumentNotification". Did you mean "documentId"?
```

Both inbox queries now do this: `LinearInboxClient.inboxQuery` and `GraphQL/Operations/Inbox.graphql`. Each reads `issue` and `comment` through `... on IssueNotification`, `project`, `projectUpdate` and `comment` through `... on ProjectNotification`, `pullRequestId` through `... on PullRequestNotification`, `documentId` through `... on DocumentNotification` (that type has no `document` or `comment` object) and `initiative` through `... on InitiativeNotification`. The JSON for an inline fragment arrives flat in the node, so the decoder reads it unchanged.

### Validation run

On 2026-12-01 every document the app builds was printed from the `LinearAPI` module (a scratch executable calling the public builders, run in the `swift:6.4` image) and validated against the pinned schema. The codegen set and the spike documents were validated from their files.

| Document | Sent by | Result |
| --- | --- | --- |
| `LinearInboxClient.inboxQuery` | inbox poll | failed on `url`, valid after the fix |
| `IssueDetailQuery.issue`, `.comments` | detail pane | valid |
| `LinearViewerClient.viewerQuery` | sign-in (account name) | valid |
| `LinearCommentClient.commentCreateMutation` | reply | valid |
| `PullRequestLinksQuery.document` | Reviews bucket (PR to issue) | valid |
| `InboxMutation.setRead`, `.snooze`, `.archive`, `.archiveAll`, `.unarchive`, `.markRead` | inbox actions | valid |
| `InboxMutation.markUnread`, `.archive(notificationIDs:)` | bulk unread and archive (PAS-3060) | same fields and arguments as `.markRead` and `.archive`, aliased |
| `GraphQL/Operations/*.graphql` | Apollo codegen (not used by the app yet) | valid |
| `Scripts/api-spike/*.graphql` | spike only | valid |

## Notification model

### Concrete types

These types implement `Notification`. `__typename` returns one of them:

`AgentSessionNotification`, `CustomerNeedNotification`, `CustomerNotification`, `DocumentNotification`, `InitiativeNotification`, `IssueNotification`, `OauthClientApprovalNotification`, `PostNotification`, `ProductAnnouncementNotification`, `ProjectNotification`, `PullRequestNotification`, `UsageAlertNotification`, `WelcomeMessageNotification`, `WorkflowDefinitionNotification`, `WorkspaceAnnouncementNotification`.

LinUI picks the sidebar bucket from `__typename` (`InboxCategory(typename:)` in `LinUICore/Models.swift`). Types it does not know sort into Other.

### Categories

`category` is `NotificationCategory!`, an enum:

`appsAndIntegrations`, `assignments`, `billing`, `commentsAndReplies`, `customers`, `documentChanges`, `feed`, `loops`, `mentions`, `postsAndUpdates`, `reactions`, `reminders`, `reviews`, `statusChanges`, `subscriptions`, `system`, `triage`.

These describe *why* you were notified (a mention, an assignment), not *what* the notification is about. LinUI uses `category` only for the row icon.

### Types (`type` strings)

Not verified live. The schema types `type` as `String!` and does not list its values. `api-spike.sh read` records every `__typename`, `type` and `category` triple in the inbox, plus the same for the first 1,000 notifications including archived ones.

finear's seeded inbox returns `issueAssignedToYou`, `issueCommentMention`, `issueStatusChanged`, `issueNewComment` and `projectAddedAsMember`. Those are finear's fixture values, so they say nothing about the full set Linear sends.

### Inbox grouping

From the schema descriptions:

- `inboxNotifications` returns one notification per group of related activity and leaves out archived and snoozed groups. `first` defaults to 50. `unreadOnly` is available.
- `inboxNotificationUpdate` changes read or snooze state for the **whole group**. The payload has the requested `notification` and every changed notification in `updatedNotifications`. `snoozedUntilAt: null` unsnoozes.
- `notificationArchive` archives **one** notification. The rest of its group stays active. `notificationArchiveAll` archives a group, and `notificationUnarchive` undoes a single archive.
- There is no inbox-wide mark-read. `notificationMarkReadAll` takes a `NotificationEntityInput` (one entity), so `InboxMutation.markRead` sends one aliased `inboxNotificationUpdate` per row.
- There is no notification delete. The pinned schema (`LINEAR_SCHEMA_COMMIT` in `Scripts/codegen.sh`) has no `notificationDelete` and no `notificationsMarkAsRead`; the similar names are `notificationSubscriptionDelete` (subscriptions) and `Subscription.notificationDeleted` (a subscription, not a mutation). LinUI offers Archive instead and shows no Delete control. Document live evidence here before adding one.
- Bulk unread and archive (PAS-3060) use the same aliasing as mark-read: `inboxNotificationUpdate(id:, input: { read: false })` and `notificationArchiveAll(input: { id: })` per row, 50 rows per request.

Archiving a row archives its whole group (PAS-3072). `notificationArchive(id:)` on the representative only archives that notification, and the group comes back on the next poll under another notification's id. finear shows this with its seeded ENG-1 stack: after `notificationArchive` on `…0152`, `inboxNotifications` lists the stack as `…0151`. LinUI sends `notificationArchiveAll(input: { id: <representative id> })` for a row, a multi-selection and archive rules, and undoes it with one `notificationUnarchive` per id in the payload's `notifications`. Not verified live yet: that Linear resolves `NotificationEntityInput.id` to the representative's group the way finear does. `api-spike.sh mutate` checks whether the notification is still listed afterwards.

### Confirmed changes and polls

A poll can carry the state from before a mutation: it was in flight when the mutation ran, or Linear answered it before the write reached `inboxNotifications`. `InboxState` keeps each confirmed change on top of polls until a poll shows it (the row read or unread, gone after archive or snooze, back after undo), trimming it row by row. After `InboxState.settlingTimeout` (5 minutes) of contradicting polls the server wins, since the row was most likely changed elsewhere. `FinearInboxSyncTests` (opt-in, `LINUI_FINEAR_URL`) runs each action against such a stale poll. finear needs `inboxNotificationUpdate` and `notificationArchiveAll` for it.

## Pull request notifications

`PullRequestNotification` has `pullRequestId: String!` and `pullRequestCommentId: String`. The public schema has no `PullRequest` type and no `pullRequest(id:)` query, so a PR notification cannot be resolved to a repository, number or URL through a documented field.

The review pane gets GitHub URLs from issue attachments. `Attachment` has `url: String!`, `sourceType: String`, `metadata: JSONObject!`, `title`, `subtitle` and `issue: Issue!`. `PullRequestLinksQuery` looks attachments up with `attachments(filter: { url: { in: $urls } })`. `in` is an exact match, so it depends on the stored URL format.

`api-spike.sh read` checks whether `pullRequestId` matches an attachment `id`, or appears anywhere in attachment metadata. If neither matches, a PR notification on its own cannot open the review pane, and LinUI reaches a PR only through an issue's attachment or GitHub's review requests (the Reviews bucket).

Live introspection of `api.linear.app` (2026-12-01, no token needed for `__type`) confirms the same field list on the live API: the `PullRequestNotification` fields are the interface fields plus `pullRequestId` and `pullRequestCommentId`, and there is no `PullRequest` type. Whether a review request came from a GitHub team is not exposed either. See [review-requests.md](review-requests.md).

## GitHub attachments

Not verified yet:

- whether GitHub PR links report `sourceType == "github"` (the spike groups every attachment by `sourceType` and lists which ones have PR URLs)
- the URL shape. The spike reduces each URL to `https://github.com/{owner}/{repo}/pull/{number}` or `… (other)`, so repository names stay out of the summary. `PullRequestURLParser` already accepts trailing segments such as `/files`.
- the `metadata` key paths and value types, and whether `metadata.url` equals `url`

finear has no root `attachments` query, so the mock run could not exercise this part.

## OAuth tokens

From the docs (not checked live):

- Since 2026-04-01 every OAuth app uses refresh tokens. An authorization-code access token lives 24 hours. The examples show `"expires_in": 86399`. Use `expires_in` rather than hard-coding the lifetime.
- A refresh token expires 30 days after it is issued. Each refresh returns a new access token **and** a new refresh token, with a fresh 30 days. API calls do not extend either lifetime, so an app left unopened for 30 days must sign in again.
- An access token that came from PKCE refreshes with `client_id` alone. No client secret is needed, which suits a native app.
- If a refresh succeeds but its response is lost, the same refresh token can be retried within 30 minutes of that refresh to get the replacement credentials. The docs ask clients to coordinate refreshes that share one authorization and to store the new pair together.
- The token response's `scope` is a space-separated string (`"read write"`), even though the authorize request takes a comma-separated list. Apps created before 2023-12-01 get an array instead.
- Tokens can be revoked or replaced before they expire, so a 401 has to trigger a refresh or a new sign-in even when `expires_in` has not passed.

`api-spike.sh refresh` records the real `expires_in`, `scope`, whether the refresh token rotated, whether the old access token still works after a refresh, and, with `SPIKE_REUSE_OLD_REFRESH=1`, what reusing the old refresh token returns.

On finear the script recorded `expires_in: 86400`, `scope: "read write"`, a rotated refresh token, a 401 for the old access token, and the same new pair when the old refresh token was reused. That matches the docs, but it is finear's implementation of them.

## Rate limits

From the docs (not checked live):

| Limit | OAuth app | Header |
| --- | --- | --- |
| Requests | 5,000 per user per hour | `X-RateLimit-Requests-Limit`, `-Remaining`, `-Reset` (epoch ms) |
| Complexity | 2,000,000 points per user per hour | `X-RateLimit-Complexity-Limit`, `-Remaining`, `-Reset`; `X-Complexity` for the query |
| Single query | 10,000 points | rejected when exceeded |
| Per endpoint | varies | `X-RateLimit-Endpoint-Requests-*`, `X-RateLimit-Endpoint-Name` |

A rate-limited response has the `RATELIMITED` error code. Linear discourages polling and recommends webhooks. LinUI's polling interval has to fit within 5,000 requests per hour shared by every client of the same user.

Rough cost by the documented formula (0.1 per field, 1 per object, connections multiply by `first` or 50): `Inbox` with 50 rows is about 650 points and `IssueDetail` about 350. Both are far below the 10,000 cap. A 60-second poll of `Inbox` uses 60 requests and about 39,000 points per hour. finear, which implements the same formula, reported `X-Complexity: 314` for the codegen `IssueDetail`.

Live: an unauthenticated request got HTTP 401 with `AUTHENTICATION_ERROR` and no rate-limit headers.

## Running the live checks

Requirements: `curl`, `jq`, `openssl`, a Linear OAuth app with PKCE, and its client ID in `Config/oauth.json` or `LINEAR_CLIENT_ID`.

```sh
# 1. Sign in twice: once read,write, once read-only (the read-only token is for the scope check).
Scripts/api-spike.sh login read,write
Scripts/api-spike.sh login read

export LINEAR_ACCESS_TOKEN="$(jq -r .access_token build/api-spike/tokens-read-write.json)"
export LINEAR_READ_ONLY_TOKEN="$(jq -r .access_token build/api-spike/tokens-read.json)"
export LINEAR_REFRESH_TOKEN="$(jq -r .refresh_token build/api-spike/tokens-read-write.json)"

# 2. Read-only checks: inbox, issue detail, type and category lists, GitHub attachments.
Scripts/api-spike.sh read

# 3. Read, unread, snooze, unsnooze, archive and unarchive one inbox notification.
#    Each change is undone. Set NOTIFICATION_ID to choose the notification.
Scripts/api-spike.sh mutate

# 4. One refresh. SPIKE_REUSE_OLD_REFRESH=1 also tests the 30-minute reuse window.
SPIKE_REUSE_OLD_REFRESH=1 Scripts/api-spike.sh refresh
```

Output goes to `build/api-spike/`, which git ignores. Raw responses and token files stay there. `summary.md`, `summary-mutate.md` and `summary-refresh.md` contain only counts, field names, type strings, URL shapes and headers, with no issue titles, comment bodies or repository names. They are meant to be pasted into this file.

The script sends `GraphQL/Operations/Inbox.graphql` and `IssueDetail.graphql` (the codegen set, with `__typename` added the way Apollo sends it) and the documents in `Scripts/api-spike/`. The three mutation files there match `InboxMutation` in `Sources/LinearAPI/InboxMutations.swift`. Each operation goes out as its own document, so a server that lacks one field fails only that check.

To try the script without a Linear account, point it at finear with `LINEAR_GRAPHQL_URL`, `LINEAR_AUTHORIZE_URL` and `LINEAR_TOKEN_URL`, and sign in with finear's public PKCE client `30000000-0000-4000-8000-000000000002` and redirect `http://127.0.0.1:5555/callback`. finear has no root `attachments` query and no `inboxNotificationUpdate`, so those steps report errors there.

Linear Diffs has no public API for its Guide. The web client reads the feature through its private, session-authenticated sync API. LinUI loads PRs from GitHub.
