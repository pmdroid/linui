# LinUI push relay

An optional server that sends Apple push notifications when something new lands in your Linear inbox. Linear has no webhook for a user's inbox, so the relay holds a read-only Linear grant per user, polls `inboxNotifications`, and calls APNs.

You only need this for iOS push. The macOS app polls Linear itself and works the same with or without a relay. Read [THREAT_MODEL.md](THREAT_MODEL.md) before you run one: the relay stores Linear tokens.

It is a single Bun process with a SQLite file. Nothing else is required.

## How fast

Every session with a registered device is polled every 30 seconds by default. The scheduler wakes every 2 seconds to find due sessions. A notification created just after a poll is picked up by the next one, so the push leaves the relay at most about 32 seconds after Linear created the notification, plus Linear and APNs request time. `RELAY_POLL_INTERVAL_SECONDS` accepts 10 to 50. The cap keeps that worst case under a minute.

With a Linear webhook configured (below), an issue or comment event in the workspace pulls the next poll forward to the next scheduler tick. The relay never polls one user more than once every 10 seconds.

Each poll is one GraphQL request per user, so 30 seconds means 120 requests per user per hour.

## Running it

```sh
cd relay
bun install
bun test
RELAY_ENCRYPTION_KEY="$(openssl rand -base64 32)" \
LINEAR_CLIENT_ID=... \
APNS_MODE=log \
bun run start
```

`APNS_MODE=log` prints pushes in place of sending them. For real pushes, set the four `APNS_*` values instead.

Put it behind a TLS-terminating reverse proxy. It listens on `127.0.0.1:8790` by default.

### Configuration

| Variable | Required | Default | Meaning |
| --- | --- | --- | --- |
| `RELAY_ENCRYPTION_KEY` | yes | | 32 random bytes, base64. Seals tokens at rest. Losing it means every user re-registers. |
| `LINEAR_CLIENT_ID` | yes | | The LinUI OAuth app's client id. The app and the relay use the same OAuth app. |
| `LINEAR_CLIENT_SECRET` | no | | Only if your OAuth app is confidential. PKCE apps leave it unset. |
| `LINEAR_WEBHOOK_SECRET` | no | | Turns on `POST /v1/webhooks/linear`. |
| `RELAY_ALLOWED_ORGANIZATION_IDS` | no | any | Comma-separated Linear organization ids that may register. Set this on any relay reachable from the internet. |
| `APNS_TEAM_ID`, `APNS_KEY_ID` | yes* | | From the Apple developer portal. |
| `APNS_PRIVATE_KEY` or `APNS_PRIVATE_KEY_PATH` | yes* | | The `.p8` signing key, inline or as a file path. |
| `APNS_TOPIC` | yes* | | The iOS app's bundle id. |
| `APNS_MODE` | no | | `log` skips APNs and logs alerts. Development only. |
| `RELAY_PUSH_CONTENT` | no | `minimal` | `minimal` sends a count and opaque ids. `full` adds issue title, actor, and comment text. |
| `RELAY_POLL_INTERVAL_SECONDS` | no | `30` | 10 to 50. |
| `RELAY_HOST`, `RELAY_PORT` | no | `127.0.0.1`, `8790` | Listen address. |
| `RELAY_DATABASE_PATH` | no | `data/relay.sqlite` | SQLite file. Created on first start. |
| `LINEAR_API_URL` | no | `https://api.linear.app` | Point at [finear](https://github.com/pmdroid/finear) for offline testing. |

\* Unless `APNS_MODE=log`.

### Linear webhook (optional)

A workspace admin can add a webhook in Linear's API settings pointing at `https://<relay>/v1/webhooks/linear`, with Issue and Comment events, and put its signing secret in `LINEAR_WEBHOOK_SECRET`. The relay verifies the signature and timestamp, reads only `organizationId`, and polls that organization's users early. Without the webhook, polling alone meets the one-minute target.

## API

All bodies are JSON. Everything under `/v1/session` needs `Authorization: Bearer <secret>`.

| Method and path | Body | Result |
| --- | --- | --- |
| `POST /v1/sessions` | `{"authorization": {"code", "codeVerifier", "redirectUri"}, "device"?: {"token", "environment"}}` | `201 {"sessionId", "secret", "pollIntervalSeconds", "pushContent"}` |
| `GET /v1/session` | | `{"sessionId", "status": "active" \| "reauth", "deviceCount", "pollIntervalSeconds"}` |
| `PUT /v1/session/devices/{token}` | `{"environment": "production" \| "sandbox"}` | `204` |
| `DELETE /v1/session/devices/{token}` | | `204`, or `404` if not registered |
| `DELETE /v1/session` | | `200 {"deleted": true, "revoked": bool}` |
| `POST /v1/webhooks/linear` | Linear webhook | `200`, or `401` if the signature or timestamp is bad |
| `GET /healthz` | | `200 {"ok": true}` |

Errors look like `{"error": "invalid_grant", "message": "..."}`.

### App flow

1. The user turns on push. The app runs a second Linear OAuth authorization with PKCE and `read` scope, and keeps the code and verifier without exchanging them. The relay needs its own grant: Linear rotates refresh tokens, so a shared one would sign the app out.
2. `POST /v1/sessions` with the code, the verifier, the redirect URI, and the APNs device token. The app stores the returned secret in the Keychain.
3. When APNs issues a new device token, `PUT /v1/session/devices/{token}`.
4. At launch, `GET /v1/session`. A `reauth` status means Linear revoked the relay's grant. Offer to turn push back on, which repeats step 1.
5. On sign-out, `DELETE /v1/session` before the app's own sign-out, then forget the secret. A `401` means the relay already forgot the session.

The Swift side of this flow is `PushRelayClient` in `Sources/PushRelay`.

## Layout

```
src/main.ts           Process entry: config, server, poller, shutdown
src/config.ts         Environment parsing and limits
src/crypto.ts         AES-256-GCM vault, HKDF subkeys, secret hashing
src/store.ts          SQLite schema and queries
src/linear.ts         OAuth exchange, refresh, revoke; viewer and inbox queries
src/poller.ts         Scheduling, watermark, refresh, push fan-out, stale-session sweep
src/notifications.ts  New-notification detection and APNs payloads
src/apns.ts           ES256 provider token, HTTP/2 transport, error mapping
src/webhooks.ts       Linear webhook signature check
src/server.ts         HTTP routes
test/                 bun test suites with a fake Linear and a fake APNs
```
