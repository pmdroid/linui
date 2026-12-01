# Realtime inbox over GraphQL subscriptions (PAS-3034)

Checked 2026-12-01 from a Linux runner with no Linear account.

## Result

**Unsupported, not adopted.** The endpoint exists and speaks a standard protocol, but Linear does not document it, and nobody has yet seen it deliver an event to an OAuth token. LinUI keeps polling only, with the intervals from `PollConfiguration`. We should not build on the endpoint until two things happen. A person runs `Scripts/subscription-probe.ts` with a real token and sees events arrive. Linear also has to confirm that third-party OAuth apps may use it.

What the runner could prove without credentials:

| Question | Answer | Evidence |
| --- | --- | --- |
| Is there a websocket endpoint? | Yes, `wss://api.linear.app/graphql`, the same URL as HTTP GraphQL | `101 Switching Protocols` from Cloudflare |
| Which protocol? | `graphql-transport-ws`, the protocol of the `graphql-ws` library | The server echoes `Sec-WebSocket-Protocol: graphql-transport-ws` |
| Is the old protocol accepted? | No | Subprotocol `graphql-ws` (subscriptions-transport-ws) is closed with "Subprotocol not acceptable" |
| Where is auth checked? | At `connection_init` | Without a valid token, `connection_init` closes the socket with 4002 |
| Same auth layer as HTTP? | Looks like it | The 4002 close reason is word for word the `userPresentableMessage` of the HTTP 401 |
| Do the subscriptions exist in the schema? | Yes | `type Subscription` in Linear's schema (SDK 97.1.0, finear `contracts/upstream.graphql`) |
| Are they documented? | No | linear.app/developers/graphql never mentions subscriptions. For near-realtime updates it points to webhooks |
| Does an OAuth token get events? | **Unknown** | Needs a real token, see below |
| Which `connection_init` payload key does Linear read? | **Unknown** | All four variants fail the same way with a bad token |

### Handshake transcript

Bun 1.4.4 `WebSocket` with subprotocol `graphql-transport-ws`, a bogus token, 2026-12-01T00:40Z:

```
no connection_init (wait)              open → close 4408 "Connection initialisation timeout" after 3.0 s
connection_init, no payload            open → close 4002 "You need to authenticate to access this operation."
payload { Authorization: <token> }     open → close 4002 (same reason)
payload { authorization: Bearer … }    open → close 4002 (same reason)
upgrade header Authorization: Bearer … open → close 4002 (same reason)
subscribe before connection_init       open → close 4401 "Unauthorized"
subprotocol graphql-ws (legacy)        101  → close "Subprotocol not acceptable"
```

The HTTP endpoint with the same bogus bearer:

```
POST https://api.linear.app/graphql  →  401
{"errors":[{"message":"Authentication required, not authenticated",
  "extensions":{"code":"AUTHENTICATION_ERROR",
  "userPresentableMessage":"You need to authenticate to access this operation.", ...}}]}
```

4408, 4401 and the 3 s init timeout are `graphql-ws` server defaults. 4002 is Linear's own code. Since the default init timeout was never changed, the server is probably a stock `graphql-ws` setup, not something written for outside clients.

### Notification subscriptions in the schema

None of them take arguments. Each returns the `Notification` interface.

```graphql
notificationCreated: Notification!
notificationUpdated: Notification!      # read, snooze, unsnooze
notificationArchived: Notification!
notificationUnarchived: Notification!
notificationDeleted: Notification!
```

Since there is no filter argument, the server must decide whose notifications to send. It is most likely the authenticated user's, but that is unverified. If it sent the whole workspace, we could not use it.

## Finishing the check with a real token

```sh
LINEAR_TOKEN=lin_oauth_... bun Scripts/subscription-probe.ts 10
```

A personal API key (`lin_api_...`) also works for the check. The OAuth token matters more, because it is what LinUI would use. The script never prints the token. It tries each way of passing the token until it gets `connection_ack`. Then it subscribes to created, updated and archived and logs each event for 10 minutes. While it runs, have someone mention you, then mark an inbox item read and archive another. Paste the output below and record:

1. Which variant got `connection_ack`, or "none" (that means OAuth tokens are refused).
2. Whether all three event kinds arrived, and how soon after the action in the app.
3. Whether events only cover your own inbox. Have a teammate get a notification you are not part of.
4. Whether the server sends `ping`, and whether it drops the socket while idle (close code and when).

The script's subscription documents validate against the pinned schema with graphql-js 16.

## Question for Linear

Post in the Linear API Slack community, or send to support@linear.app:

> Our native macOS client (OAuth app with PKCE, `read` + `write` scopes) shows a user's inbox. Today it polls `notifications` every 60 s. Your schema has `Subscription.notificationCreated` / `notificationUpdated` / `notificationArchived`, and `wss://api.linear.app/graphql` accepts the `graphql-transport-ws` protocol.
>
> 1. Are GraphQL subscriptions supported for third-party OAuth apps, or are they internal and may change without notice?
> 2. If supported, how should the token go in `connection_init`: `{ "Authorization": "Bearer …" }` or something else?
> 3. Do notification subscriptions deliver only the authenticated user's notifications?
> 4. Are there limits on connections per user or per app, and do subscriptions count against the request or complexity rate limits?
> 5. If not supported, is a webhook for inbox notifications planned? Today's webhook resources do not cover the inbox, so a desktop client cannot get them without a server.

Record the answer and its date here. Without a "yes" to question 1, the result stays "unsupported".

## If Linear says yes

We would use events only to trigger an immediate `notifications` refetch. We would not apply them as diffs, so the polled list stays the source of truth and an event we miss costs at most one interval. Planned behaviour, in LinUICore so Linux tests cover it:

- While the socket is healthy (acked, and a `pong` or event arrived within two keepalive periods), the active interval relaxes from 60 s to 300 s and the inactive one from 300 s to 900 s. `PollPlanner` already has the minimum spacing and rate-limit block that should throttle event-triggered refreshes.
- When the socket closes or goes silent, the normal intervals return at once and one poll goes out to cover the gap.
- Reconnect with exponential backoff plus jitter, starting at 1 s and capped at 5 minutes. Reset the backoff after a connection has stayed acked for a minute.
- On 4002 or 4401, refresh the token through `TokenStore` and try once more. On a second auth failure, stop until the next sign-in.
- On 4406, 4400 or a schema error in `error`, disable subscriptions for the session and keep polling. Those mean Linear changed the protocol or the schema.
- Settings gets an "Instant updates (experimental)" toggle, off by default, so a breaking change on Linear's side never costs more than one release.
