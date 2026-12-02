# Team review requests vs direct review requests

Spike for PAS-3046. The first mute rule (PAS-3047, built as `InboxRule.teamReviewRequests` with `ReviewRequestClassifier` implementing rule 1 below) hides review requests that reached the signed-in user only through a GitHub team, usually a CODEOWNERS team, and keeps the ones addressed to the user personally. This page records whether each source can tell the two apart, what the filter engine should match on, and what it does when it can't tell.

All checks ran on 2026-12-01. `Scripts/review-request-spike.sh` reproduces them (see [Reproducing](#reproducing)).

## Result

- **Linear can't tell them apart through its public API.** Linear knows the difference internally. Its settings have separate "Review requests" and "GitHub team review requests" toggles. But nothing in the public schema carries it: no field, no enum value, no queryable setting. A `PullRequestNotification` also can't be resolved to a pull request, so LinUI can't ask GitHub either.
- **GitHub can tell them apart**, in two ways that need no team-membership lookup:
  - in the Reviews bucket, by running `user-review-requested:@me` next to the existing `review-requested:@me` search;
  - for a single pull request, with `GET /repos/{owner}/{repo}/pulls/{number}/requested_reviewers`.
- **Fallback**: when a request can't be classified, it stays visible. For Linear inbox rows this is always the case today. Users who want team requests out of the Linear inbox can turn off Linear's own "GitHub team review requests" setting.

## Linear

### Evidence

Live introspection of `https://api.linear.app/graphql` (it answers `__type` queries without a token), plus Linear's SDK schema at `31f4dd9`, the commit `Scripts/codegen.sh` pins. `master` had the same file (same SHA-256) on 2026-12-01.

| Question | Answer | Source |
| --- | --- | --- |
| Fields on `PullRequestNotification` | `id`, `createdAt`, `updatedAt`, `archivedAt`, `type`, `actor`, `externalUserActor`, `user`, `readAt`, `emailedAt`, `snoozedUntilAt`, `unsnoozedAt`, `category`, `botActor`, `pullRequestId`, `pullRequestCommentId`. Nothing about who or what was requested. | live introspection |
| `title`, `subtitle`, `url`, a `pullRequest` object | None of them on `PullRequestNotification` or the `Notification` interface. There is no `PullRequest` type and no `pullRequest(id:)` query. | live introspection |
| `OtherNotificationType` | Not in the live API at all (`__type` returns `null`). It exists only in the SDK file, as the type of `OtherNotificationWebhookPayload.type`, the webhook payload. Its review values are `pullRequestReviewRequested` and `pullRequestReviewRerequested`. No team-specific value, and no `issueReviewRequested`. | live introspection, SDK schema |
| `Notification.type` | A free-form `String!`. Its values aren't listed anywhere in the API. | live introspection |
| `category` | `NotificationCategory` has one review value, `reviews`. | live introspection |
| Team review setting | `UserSettings.notificationCategoryPreferences` has one `reviews` entry with `mobile`, `desktop`, `email` and `slack` booleans. The "GitHub team review requests" toggle isn't exposed, so LinUI can't read or change it. | live introspection |
| `GithubTeam` | A public type (`name`, `slug`, `description`, `avatarUrl`, `organization`, `lastSeen`; "GitHub teams can be requested as PR reviewers"), but no field or query returns it. | live introspection, SDK schema |
| Team-related view settings | `ViewPreferencesValues.showTeamReviews` and `reviewFieldGithubTeam` only control Linear's own Reviews list. | live introspection |
| Team size limit | "applies only to GitHub teams with 10 or fewer members" ([Code & reviews](https://linear.app/docs/code-and-reviews)); "team review requests are only sent for GitHub teams with 10 or fewer members" ([Diffs guide](https://linear.app/enablement/guides/diffs)). | Linear docs |

**Not verified live:** the `type` string Linear sends for a team review request. It could be `pullRequestReviewRequested`, like a personal request, or an undocumented string. That needs a signed-in user who has received both kinds; see [Open item](#open-item). If it turns out to be a distinct string, the Linear side becomes a one-line match on `type`, and the rest of this page still applies to the Reviews bucket.

### What a Linear row looks like

The public fields of a team request and a direct request are the same: the same typename, the same category, an opaque `pullRequestId`, and the person who asked as `actor` (or `externalUserActor` when they have no Linear account). Shape from live introspection, values redacted. This is **not** a captured response:

```json
{
  "__typename": "PullRequestNotification",
  "id": "<id>",
  "type": "pullRequestReviewRequested",
  "category": "reviews",
  "createdAt": "2026-12-01T00:00:00.000Z",
  "readAt": null,
  "archivedAt": null,
  "snoozedUntilAt": null,
  "actor": { "id": "<actorId>", "displayName": "<name>" },
  "externalUserActor": null,
  "botActor": null,
  "user": { "id": "<userId>" },
  "pullRequestId": "<pullRequestId>",
  "pullRequestCommentId": null
}
```

A team request is expected to look the same, possibly with a different `type`. Captured samples of both are the open item below.

## GitHub

### Evidence

Checked against public pull requests in `elastic/kibana`, which requests CODEOWNERS teams on most PRs, from a token outside the `elastic` org. Logins and team slugs are redacted below. "The reviewer" is one Kibana maintainer.

**Search.** [GitHub's docs](https://docs.github.com/en/search-github/searching-on-github/searching-issues-and-pull-requests#search-by-requested-reviewer) say `review-requested:USER` includes requests to teams the user is on, and `user-review-requested:@me` "matches pull requests that you have directly been asked to review". Live, for the reviewer:

| Query (`repo:elastic/kibana is:pr is:open …`) | `total_count` |
| --- | --- |
| `review-requested:<reviewer>` | 90 |
| `user-review-requested:<reviewer>` | 2 |

So the Reviews bucket's `review-requested:@me` (PAS-3033) does include team requests, and 88 of these 90 came only through a team. `user-review-requested:` also accepts a login, not just `@me`. The search items themselves have no reviewer fields (`assignee`, `assignees`, `user`, `pull_request`, … but no `requested_*`), so the difference is visible only by comparing the two result sets.

`team-review-requested:ORG/TEAM` doesn't help as a general matcher. It needs every team's name up front, and for a team the caller can't see it fails with HTTP 422 (`"elastic/kibana-operations" is not a valid team name.`), even though that team appears in the PR's timeline. Listing the user's teams (`GET /user/teams`) needs the GitHub App's Members organization permission, which LinUI doesn't request (see [github-auth.md](github-auth.md)).

**Per pull request.** The same PR as seen by four endpoints, from a token outside the org:

| Endpoint | Team-only PR (#308418) | Direct + team PR (#294649) |
| --- | --- | --- |
| `GET /pulls/{n}` → `requested_reviewers` / `requested_teams` | one other user / `[]` | the reviewer + one other / `[]` |
| `GET /pulls/{n}/requested_reviewers` → `users` / `teams` | one other user / **2 teams** | the reviewer + one other / **3 teams** |
| GraphQL `reviewRequests` | user node + 2 × `{requestedReviewer: null, asCodeOwner: true}` | 2 user nodes + 3 × `{requestedReviewer: null, asCodeOwner: true}` |
| `GET /issues/{n}/timeline`, `review_requested` events | `requested_team.slug` for both teams (`privacy: closed`) | `requested_team.slug` for all three |

What follows from that:

- `requested_teams` on `GET /pulls/{n}` was empty on every Kibana PR checked, although the PRs had team requests. Don't rely on it. The dedicated `requested_reviewers` endpoint listed the teams. A token from an org member may see more, but that wasn't available here.
- GraphQL returns `requestedReviewer: null` for a team the token can't see, and `asCodeOwner` still says whether CODEOWNERS added it. A null reviewer is still evidence of a team request.
- The user's own login is always visible, so "is the viewer a requested user?" can always be answered. That is the only question the matcher needs: Linear sends team notifications only to team members, and `review-requested:@me` already applies membership.
- After a reviewer submits a review, GitHub removes them from the requested users, and the PR leaves `review-requested:@me` too (docs: "Requested reviewers are no longer listed in the search results after they review a pull request"). A re-request adds the user back.

With an app installation token, `review-requested:@me` returns `total_count: 0` and no error, because the token has no user. It is not a usable test of the query.

### Samples

Produced by `Scripts/review-request-spike.sh github <reviewer>` with `SPIKE_REPO=elastic/kibana`. The viewer is `<viewer>`, other people `<user-N>`, teams `<team-N>`. Timelines are trimmed.

Team-only (#308179, in `review-requested:` but not `user-review-requested:`):

```json
{
  "search": "team-only",
  "pull": {
    "requested_reviewers": [{ "login": "<user-2>", "type": "User" }, { "login": "<user-1>", "type": "User" }],
    "requested_teams": []
  },
  "requested_reviewers_endpoint": {
    "users": [{ "login": "<user-2>", "type": "User" }, { "login": "<user-1>", "type": "User" }],
    "teams": [
      { "slug": "<team-4>", "privacy": "closed" },
      { "slug": "<team-3>", "privacy": "closed" },
      { "slug": "<team-5>", "privacy": "closed" },
      { "slug": "<team-6>", "privacy": "closed" }
    ]
  },
  "graphql_reviewRequests": {
    "totalCount": 6,
    "nodes": [
      { "asCodeOwner": true, "requestedReviewer": null },
      { "asCodeOwner": true, "requestedReviewer": null },
      { "asCodeOwner": true, "requestedReviewer": null },
      { "asCodeOwner": false, "requestedReviewer": { "__typename": "User", "login": "<user-2>" } },
      { "asCodeOwner": false, "requestedReviewer": { "__typename": "User", "login": "<user-1>" } },
      { "asCodeOwner": true, "requestedReviewer": null }
    ]
  },
  "timeline": [
    { "event": "review_requested", "requested_reviewer": null, "requested_team": { "slug": "<team-3>", "privacy": "closed" } },
    { "event": "review_requested", "requested_reviewer": { "login": "<user-2>" }, "requested_team": null }
  ],
  "matcher": "teamOnly"
}
```

Direct (#308443, in both searches):

```json
{
  "search": "direct",
  "pull": {
    "requested_reviewers": [{ "login": "<viewer>", "type": "User" }],
    "requested_teams": []
  },
  "requested_reviewers_endpoint": {
    "users": [{ "login": "<viewer>", "type": "User" }],
    "teams": []
  },
  "graphql_reviewRequests": {
    "totalCount": 1,
    "nodes": [{ "asCodeOwner": false, "requestedReviewer": { "__typename": "User", "login": "<viewer>" } }]
  },
  "timeline": [
    { "event": "review_requested", "requested_reviewer": { "login": "<viewer>" }, "requested_team": null }
  ],
  "matcher": "direct"
}
```

A search item for either one carries nothing that tells them apart:

```json
{ "html_url": "https://github.com/<owner>/<repo>/pull/<n>", "state": "open", "draft": false, "user": { "login": "<author>" }, "pull_request": { "url": "…", "html_url": "…", "diff_url": "…", "patch_url": "…", "merged_at": null } }
```

## Recommended matcher

The filter engine classifies each review request as one of three routes, and the "team review requests" mute rule hides only `teamOnly`:

```swift
enum ReviewRequestRoute { case direct, teamOnly, unknown }
```

Rules, in order. The first that applies wins:

1. **Reviews bucket row.** Each poll fetches `review-requested:@me` (already done) and `user-review-requested:@me` with the same parameters. A PR in both is `direct`. A PR only in the first is `teamOnly`. If the second search failed, returned `incomplete_results: true`, or hit the 1,000-result cap, the row is `unknown`. This costs one extra search request per poll and needs no new GitHub permission.
2. **A row whose PR is known** (a Linear row once it can be resolved, or a bucket row when rule 1 had no data): `GET /repos/{o}/{r}/pulls/{n}/requested_reviewers`. The viewer's login in `users` (case-insensitive) → `direct`. Otherwise, a non-empty `teams` → `teamOnly`. Otherwise → `unknown`. If the bucket's `review-requested:@me` set is available and doesn't contain the PR, the request is no longer pending (for example the viewer already reviewed it), so return `unknown` rather than `teamOnly`. The GraphQL equivalent works too: the viewer's `User` node → `direct`, any `Team` node or `requestedReviewer: null` → team. Don't use `requested_teams` from `GET /pulls/{n}`.
3. **Linear `PullRequestNotification`** (`type` `pullRequestReviewRequested` or `pullRequestReviewRerequested`): `pullRequestId` can't be turned into a PR through the public API, so → `unknown`. If `Scripts/api-spike.sh read` later shows that `pullRequestId` matches an attachment `id` or appears in attachment metadata, resolve the URL that way and use rule 2. If the open item finds a team-specific `type` string, match on it here and skip GitHub entirely.
4. Anything else, including errors, missing GitHub sign-in, 404/403 on the PR and SSO-blocked orgs → `unknown`.

**Fail open:** `unknown` is always shown. A mute rule must never hide a request it couldn't prove was team-only, because hiding a personal review request costs more than showing a team one.

### Fallback by source

| Source | Today | Fallback |
| --- | --- | --- |
| GitHub Reviews bucket | Fully classifiable with rule 1, or rule 2 per PR. | `unknown` → shown. |
| Linear inbox review-request rows | Not classifiable (rule 3). | Shown. The rule editor should say that Linear rows can't be filtered by this rule yet, and point to Linear › Settings › Account › Code & reviews › **GitHub team review requests**, which stops team requests at the source. That toggle only matters for teams with 10 or fewer members, since Linear never sends inbox rows for larger teams. |

Because of that size limit, the Reviews bucket is where most team-only requests show up (88 of 90 for the Kibana reviewer), so the bucket is where the rule matters most.

## Open item

Capture one team and one direct review request from a real Linear inbox. This needs a Linear account that has received both kinds through Linear's GitHub integration:

```sh
Scripts/api-spike.sh login read
LINEAR_ACCESS_TOKEN="$(jq -r .access_token build/api-spike/tokens-read.json)" \
  Scripts/review-request-spike.sh linear
```

It writes `linear.summary.json` (`__typename`/`type`/`category` counts and the shape of `pullRequestId`) and `linear.samples.redacted.json` (one redacted row per `type` string) to `build/review-request-spike/`. To tell which row was which, match `createdAt` and `actor` in the raw `linear.nodes.json` against the PRs in GitHub. Paste the redacted rows into [What a Linear row looks like](#what-a-linear-row-looks-like).

## Reproducing

```sh
# Linear schema, no token needed.
Scripts/review-request-spike.sh schema

# GitHub. With a user token, LOGIN defaults to @me. With an app installation
# token, name a login whose requests are in public repositories.
GITHUB_TOKEN=... Scripts/review-request-spike.sh github
GITHUB_TOKEN=... SPIKE_REPO=elastic/kibana Scripts/review-request-spike.sh github <login>
```

The `github` mode runs both searches, then fetches `GET /pulls/{n}`, `GET /pulls/{n}/requested_reviewers`, the timeline and GraphQL `reviewRequests` for the first team-only and the first direct PR, and runs the rule-2 matcher on them.

## Opening a review request

The notification banner sits above the shared pull request review. The file tree, diff and review footer load with GitHub data. Click **Ask Codex** to start a suggestion from the notification, even if automatic requests are enabled for reviews you navigate to yourself.
