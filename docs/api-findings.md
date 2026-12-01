# Linear API findings

Spike for PAS-3016. This file records what has been checked about the Linear API that LinUI depends on, how it was checked, and what is still open.

There are three kinds of evidence:

- **Schema**: the operations in `GraphQL/Linear/` were validated with graphql-js 16 against Linear's published schema, [`packages/sdk/src/schema.graphql`](https://github.com/linear/linear/blob/31f4dd9db7020b6c6a472b7cdf58be900115a02d/packages/sdk/src/schema.graphql) at commit `31f4dd9` (2026-11-25).
- **Docs**: Linear's developer docs, [OAuth 2.0 authentication](https://linear.app/developers/oauth-2-0-authentication) and [Rate limiting](https://linear.app/developers/rate-limiting), read on 2026-12-01.
- **Live**: responses from `api.linear.app`. So far the only live calls were unauthenticated, because no OAuth token was available where the spike ran. `Scripts/api-spike.sh` runs the authenticated checks and writes summaries that can be pasted into this file (see [Running the live checks](#running-the-live-checks)).

## Status of the plan's unverified items

| Item | Status | Evidence |
| --- | --- | --- |
| `Inbox` query fields exist | Verified (schema) | `GraphQL/Linear/Inbox.graphql` validates. The sketch needed inline fragments. See [Query fixes](#query-fixes). |
| `IssueDetail` query fields exist | Verified (schema) | `GraphQL/Linear/IssueDetail.graphql` validates. |
| Mutation names and inputs | Verified (schema) | `inboxNotificationUpdate(id, input: { read, snoozedUntilAt })`, `notificationArchive(id)` and `notificationUnarchive(id)` validate. |
| Notification `category` values | Verified (schema) | A closed enum with 17 values. None of them is `issue`, `project` or `pullRequest`. See [Categories](#categories). |
| Notification `type` strings | **Not verified** | `type` is a free-form `String!` in the schema. Needs `api-spike.sh read`. |
| GitHub PR attachment `metadata` keys | **Not verified** | `metadata` is an untyped `JSONObject!`. Needs `api-spike.sh read`. |
| GitHub PR attachments use `sourceType == "github"` | **Not verified** | `sourceType` is a free-form `String`. Filtering on `sourceType: { eq: "github" }` is valid in the schema. Needs `api-spike.sh read`. |
| PR URL format `https://github.com/{owner}/{repo}/pull/{n}` | **Not verified** | Needs `api-spike.sh read`. |
| A PR notification can be mapped to a GitHub URL | **At risk** | `PullRequestNotification` exposes only an opaque `pullRequestId`. No public type or query resolves it. See [Pull request notifications](#pull-request-notifications). |
| Inbox mutations need `write` and work with it | **Not verified** | The schema does not encode scopes. Docs say `read` is always granted and `write` covers general writes. Needs `api-spike.sh mutate` with a read-only and a read,write token. |
| Refresh: `expires_in`, rotation | Documented, **not verified live** | See [OAuth tokens](#oauth-tokens). Needs `api-spike.sh refresh`. |
| Rate-limit headers | Documented, **not verified live** | See [Rate limits](#rate-limits). Unauthenticated 401 responses carry no rate-limit headers (live). |

## Query fixes

A sketch that selects the fields the current decoders read (`InboxNotificationsDecoder`, `IssueDetailDecoder`) directly on the inbox node fails validation:

```
Cannot query field "comment" on type "Notification". Did you mean to use an inline fragment on "InitiativeNotification", "IssueNotification", or "ProjectNotification"?
Cannot query field "issue" on type "Notification". Did you mean to use an inline fragment on "IssueNotification"?
Cannot query field "project" on type "Notification". Did you mean to use an inline fragment on "ProjectNotification"?
Cannot query field "projectUpdate" on type "Notification". Did you mean to use an inline fragment on "ProjectNotification"?
Cannot query field "pullRequestId" on type "Notification". Did you mean to use an inline fragment on "PullRequestNotification"?
Cannot query field "comment" on type "DocumentNotification". Did you mean "commentId"?
Cannot query field "document" on type "DocumentNotification". Did you mean "documentId"?
```

`inboxNotifications` returns `NotificationConnection`, and its nodes are the `Notification` interface. Only the interface's own fields can be selected without a fragment: `id`, `type`, `category`, `readAt`, `snoozedUntilAt`, `unsnoozedAt`, `emailedAt`, `createdAt`, `updatedAt`, `archivedAt`, `actor`, `botActor`, `externalUserActor` and `user`. Everything else needs an inline fragment. `GraphQL/Linear/Inbox.graphql` now:

- selects `__typename`, which is a more reliable bucket key than `category` (see below)
- reads `comment` and `issue` through `... on IssueNotification`
- reads `comment`, `project` and `projectUpdate` through `... on ProjectNotification`
- reads `pullRequestId` and `pullRequestCommentId` through `... on PullRequestNotification`
- reads `documentId` and `commentId` through `... on DocumentNotification`, because that type has no `document` or `comment` object
- reads `initiative` through `... on InitiativeNotification`
- selects `botActor`, because integration notifications (GitHub, for example) may have a bot instead of a user `actor`

`GraphQL/Linear/IssueDetail.graphql` validated as sketched. It adds `attachments` with `sourceType`, `url` and `metadata` for the review pane, and an explicit `comments(first: 100)`.

The decoders and test fixtures still use the old flat shape and category names. The JSON for an inline fragment arrives flat in the node, so the decoders keep working once the query changes. Only the category mapping is wrong (next section).

## Notification model

### Concrete types

These types implement `Notification`. `__typename` returns one of them:

`AgentSessionNotification`, `CustomerNeedNotification`, `CustomerNotification`, `DocumentNotification`, `InitiativeNotification`, `IssueNotification`, `OauthClientApprovalNotification`, `PostNotification`, `ProductAnnouncementNotification`, `ProjectNotification`, `PullRequestNotification`, `UsageAlertNotification`, `WelcomeMessageNotification`, `WorkflowDefinitionNotification`, `WorkspaceAnnouncementNotification`.

### Categories

`category` is `NotificationCategory!`, an enum:

`appsAndIntegrations`, `assignments`, `billing`, `commentsAndReplies`, `customers`, `documentChanges`, `feed`, `loops`, `mentions`, `postsAndUpdates`, `reactions`, `reminders`, `reviews`, `statusChanges`, `subscriptions`, `system`, `triage`.

These describe *why* you were notified (a mention, an assignment). They do not describe *what* the notification is about. `InboxCategory(rawValue:)` in `LinUICore` expects `issue`, `project`, `pullRequest`, `document`, `initiative` and `system`. Only `system` can match. Every other row reaches the decoder's fallback, which buckets by payload: `pullRequestId`, then `issue`, then `project`. Today the fallback happens to give the buckets the README describes. Keying the bucket on `__typename` would make that explicit instead of relying on a category lookup that never matches. The `category` values in `Tests/LinearAPITests/Fixtures/inbox.json` are not values the API can return.

### Types (`type` strings)

Not verified yet. The schema types `type` as `String!` and does not list its values. `api-spike.sh read` records every `__typename`, `type` and `category` triple in the inbox, plus the first 1,000 notifications including archived ones.

### Inbox grouping

From the schema descriptions:

- `inboxNotifications` returns one notification per group of related activity and leaves out archived and snoozed groups. `first` defaults to 50. `unreadOnly` is available.
- `inboxNotificationUpdate` changes read or snooze state for the **whole group**. The payload has the requested `notification` and every changed notification in `updatedNotifications`. `snoozedUntilAt: null` unsnoozes.
- `notificationArchive` archives **one** notification. The rest of its group stays active. `notificationArchiveAll` archives a group, and `notificationUnarchive` undoes a single archive.

Not verified yet: whether a group stays in `inboxNotifications` after only its representative notification is archived. If it does, archiving from the inbox row needs `notificationArchiveAll`. `api-spike.sh mutate` checks whether the notification is still listed afterwards.

`notificationUpdate(id, input: NotificationUpdateInput!)` also exists and changes one notification without touching its group.

## Pull request notifications

`PullRequestNotification` has `pullRequestId: String!` and `pullRequestCommentId: String`. The public schema has no `PullRequest` type and no `pullRequest(id:)` query, so a PR notification cannot be resolved to a repository, number or URL through a documented field.

The review pane gets GitHub URLs from issue attachments. `Attachment` has `url: String!`, `sourceType: String`, `metadata: JSONObject!`, `title`, `subtitle` and `issue: Issue!`. `attachmentsForURL(url:)` looks up attachments by URL.

`api-spike.sh read` checks whether `pullRequestId` matches an attachment `id`, or appears anywhere in attachment metadata. If neither matches, a PR notification on its own cannot open the review pane. The Reviews bucket would then come from GitHub (M3), and LinUI would reach a PR only through an issue's attachment.

## GitHub attachments

Not verified yet:

- whether GitHub PR links report `sourceType == "github"` (the spike groups every attachment by `sourceType` and lists which ones have PR URLs)
- the URL shape. The spike reduces each URL to `https://github.com/{owner}/{repo}/pull/{number}` or `… (other)`, so repository names stay out of the summary. `PullRequestURLParser` already accepts trailing segments such as `/files`.
- the `metadata` key paths and value types, and whether `metadata.url` equals `url`

## OAuth tokens

From the docs (not checked live):

- Since 2026-04-01 every OAuth app uses refresh tokens. An authorization-code access token lives 24 hours. The examples show `"expires_in": 86399`. Use `expires_in` rather than hard-coding the lifetime.
- A refresh token expires 30 days after it is issued. Each refresh returns a new access token **and** a new refresh token, with a fresh 30 days. API calls do not extend either lifetime, so an app left unopened for 30 days must sign in again.
- An access token that came from PKCE refreshes with `client_id` alone. No client secret is needed, which suits a native app.
- If a refresh succeeds but its response is lost, the same refresh token can be retried within 30 minutes of that refresh to get the replacement credentials. The docs ask clients to coordinate refreshes that share one authorization and to store the new pair together.
- The token response's `scope` is a space-separated string (`"read write"`), even though the authorize request takes a comma-separated list. Apps created before 2023-12-01 get an array instead.
- Tokens can be revoked or replaced before they expire, so a 401 has to trigger a refresh or a new sign-in even when `expires_in` has not passed.

`api-spike.sh refresh` records the real `expires_in`, `scope`, whether the refresh token rotated, whether the old access token still works after a refresh, and, with `SPIKE_REUSE_OLD_REFRESH=1`, what reusing the old refresh token returns.

## Rate limits

From the docs (not checked live):

| Limit | OAuth app | Header |
| --- | --- | --- |
| Requests | 5,000 per user per hour | `X-RateLimit-Requests-Limit`, `-Remaining`, `-Reset` (epoch ms) |
| Complexity | 2,000,000 points per user per hour | `X-RateLimit-Complexity-Limit`, `-Remaining`, `-Reset`; `X-Complexity` for the query |
| Single query | 10,000 points | rejected when exceeded |
| Per endpoint | varies | `X-RateLimit-Endpoint-Requests-*`, `X-RateLimit-Endpoint-Name` |

A rate-limited response has the `RATELIMITED` error code. Linear discourages polling and recommends webhooks. LinUI's M1 polling interval has to fit within 5,000 requests per hour shared by every client of the same user.

Rough cost by the documented formula (0.1 per field, 1 per object, connections multiply by `first` or 50): `Inbox` with 50 rows is about 650 points and `IssueDetail` about 350. Both are far below the 10,000 cap. A 60-second poll of `Inbox` uses 60 requests and about 39,000 points per hour.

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

To validate the queries against a newer schema:

```sh
curl -sLO https://raw.githubusercontent.com/linear/linear/master/packages/sdk/src/schema.graphql
# then validate GraphQL/Linear/*.graphql with graphql-js or the codegen tool
```
