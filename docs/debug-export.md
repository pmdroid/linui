# Debug data export

Some inbox rows show LinUI's stand-ins instead of Linear's data. The export puts four views of a row side by side, so it is clear where the data went missing:

1. **raw**: the GraphQL node exactly as Linear sent it
2. **decoded**: the `InboxItem` that `InboxNotificationsDecoder` makes from that response
3. **cached**: the offline cache's `CachedInboxItem` payload (`WorkspaceCacheFormat`)
4. **shown**: the `InboxItem` the app shows now, with the display fields the row computes

## Where to find it (macOS)

- Right-click a row, or a multi-selection: **Export Debug Data…**. With one row selected, **Copy Debug Data** puts that row's JSON on the clipboard.
- **Help › Export Debug Bundle…** exports every row of the inbox, muted ones included.

Exports are zips saved where you pick in the save panel.

## Settings › General › Developer

| Setting | Key | Default |
| --- | --- | --- |
| Capture inbox responses and mark rows with missing data | `debug.developerMode` | off |
| Hash names and email addresses in debug exports | `debug.hashPersonalData` | on |
| Include the workspace ID in debug exports | `debug.includeWorkspaceID` | off |

With capture on, `InboxResponseCapture` keeps the last 20 inbox HTTP responses (body, status, headers) in memory. Nothing is written to disk, and turning capture off drops them. With capture off, nothing is kept.

An export first looks for each row in the capture buffer, newest response first. When a row isn't there, or capture is off, it fetches the whole inbox again with `LinearInboxClient.inboxQuery`, the same document every poll sends, and uses those responses. A row missing from both says why (`raw.source` is `unavailable`); no body is made up. The sample workspace has no Linear responses.

Capture on also shows a **Missing data** badge on rows that lack data they should have. The tooltip lists the fields.

## Bundle layout

```
linui-debug-20261201-221500/
  bundle.json            app version, build, build SHA, OS version, options,
                         capture state, cache state, optional workspace id,
                         summary, and an index of the files below
  items/001-<id>.json    one row (below)
  responses/01-meta.json source (capture or refetch), time, operation, cursor,
                         status, redacted request and response headers,
                         decode error, whether the body is byte-exact
  responses/01-body.json the response body as received; redacted JSON when
                         redaction had to change it
  queries/LinUIInbox.graphql
  logs.txt               this run's os_log lines for com.pmdroid.linui
```

Each `items/*.json`:

| Key | Holds |
| --- | --- |
| `id`, `type`, `typename` | the row and the raw node's `__typename` |
| `raw` | `source`, `capturedAt`, `response` file, `node` |
| `decoded` | the decoder's `InboxItem` for that response |
| `cached` | `status`, `formatVersion`, `payload` |
| `shown` | the `InboxItem` the app shows |
| `display` | `title`, `summary`, `snippet`, `eventLabel`, `kind`, `category`, `actor`, `url`, … |
| `matches` | whether decoded, cached and shown agree |
| `report` | `missingData`, `findings`, `nilFields`, `rawKeysNotDecoded`, `queryGaps` |

`report.findings` names each field that is nil (`missing`), empty, LinUI's stand-in (`fallback`: titles "Pull request" and "Document", the raw `type` as title, the actor "Linear", a fallback event label), or sent by Linear but ignored by the decoder (`dropped`). Findings marked `expected` are data the row should have had; they set `missingData` and the badge.

`report.queryGaps` is read from the query text: what the live query doesn't ask for this row's type, such as `externalUserActor`, `pullRequestCommentId`, a document's `commentId`, an initiative's `comment` / `initiativeUpdate`, or any inline fragment for the system notification types. A gap disappears once the query asks for it.

## Redaction

`DebugRedactor` runs over every file:

- always: OAuth tokens (`lin_oauth_…`, `lin_api_…`), GitHub tokens (`ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_`, `github_pat_`), `Bearer …` values, `Authorization`, `Cookie` and `Set-Cookie` headers, and JSON keys such as `access_token`, `refreshToken`, `client_secret`, `code_verifier` and `password`
- by default: `displayName` and `email` values, a person's `name`, email addresses in text, and every known name in text (the summary "Maya Chen commented") become `person-1a2b3c4d` / `email-1a2b3c4d`. The same input always hashes the same way. The placeholder actor "Linear", projects, teams, labels and integrations keep their names.

`Tests/LinearAPITests/InboxDebugExportTests.swift` fixtures a response with tokens in a comment, an `Authorization` request header and a `Set-Cookie` response header, and fails if any of them appear in the export.
