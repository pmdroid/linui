# Push relay threat model

The relay exists because Linear has no per-user inbox webhook. To push a new inbox notification to an iPhone, something has to hold a Linear grant for that user and poll. That something is a server we run, so it is also a place where a leak hurts. This document says what the relay holds, who might want it, what stops them, and what we accept.

LinUI does not need the relay. With no relay configured, the app never contacts it and polls Linear itself, as it does on macOS.

## What the relay stores

| Data | Where | Protection |
| --- | --- | --- |
| Linear access token and refresh token (the relay's own grant) | `sessions.credentials` | AES-256-GCM, bound to the session id |
| APNs device tokens | `devices.token` | AES-256-GCM, bound to the device row; looked up by keyed HMAC |
| Session secret (the app's bearer credential for the relay) | `sessions.secret_hash` | SHA-256 only. The relay never stores the secret |
| Linear user id and organization id | `sessions` | Plaintext, needed to route webhooks |
| Watermark: newest handled `createdAt` and the notification ids at that instant | `sessions` | Plaintext. Opaque ids, no content |

The relay does not store notification titles, comment bodies, issue data, or the app's own Linear tokens. Inbox content lives in memory for the length of one poll.

### Keys

`RELAY_ENCRYPTION_KEY` is a 32-byte master key from the environment. HKDF-SHA256 derives two subkeys from it: one seals blobs and one computes device-token lookup ids. The key never touches the database. Each sealed blob has a format byte, a random 96-bit nonce, and the GCM tag. The associated data names the row (`session:<id>` or `device:<id>`), so moving a blob into another row fails to decrypt.

There is no in-place key rotation yet. Rotating today means a new key and an empty database, after which every user re-enables push. The format byte leaves room to add rotation later.

### Why the relay has its own grant

Linear rotates refresh tokens. If the app handed its refresh token to the relay, the first refresh on either side would sign the other one out. Instead the app runs a second PKCE authorization and sends the relay only the code and verifier. The relay exchanges them for a separate grant. Revoking the relay's grant leaves the app signed in, and the reverse holds too.

The relay only reads. The app should request `read` scope for this authorization, even though its own sign-in asks for `read,write`.

## Trust boundaries

1. The LinUI app and the relay talk over HTTPS. A reverse proxy terminates TLS. The relay binds `127.0.0.1` by default and should not be exposed without TLS.
2. The relay and Linear talk over HTTPS, using `api.linear.app` and the relay's grant.
3. The relay and Apple talk over HTTP/2 with TLS to APNs, signed with the team's `.p8` key.
4. Linear's optional webhook calls the relay. The relay checks the HMAC signature with the webhook secret.

## Threats and mitigations

### Someone copies the database or a backup

They get ciphertext, hashes, user and organization ids, and watermarks. Without the master key they cannot recover Linear tokens, device tokens, or session secrets. A blob copied into another row still fails to open.

What we accept: if the key leaks along with the database, through a backup that captured the environment or a shared secrets file, everything decrypts. Keep the key in a secret manager or a root-only environment file. Keep it out of database backups.

### Someone gets a shell on the relay host

They can read the key from the process environment and decrypt every grant. That gives read access to every registered user's Linear workspace data until those grants are revoked.

What limits it:

- Grants are read-only if the app asks for `read`.
- `RELAY_ALLOWED_ORGANIZATION_IDS` keeps other workspaces off a personal relay.
- Each user can revoke the relay's grant from the authorized applications list in Linear's account settings, without touching the app.
- The relay has no admin token and no workspace-wide webhook token. One host compromise exposes registered users, not whole workspaces.

This is the main residual risk and the reason the relay is optional. Run it on a host you would trust with a read-only Linear token.

### A session secret leaks, for example from a device backup

The attacker can call the relay as that user. They can register their own APNs token and receive that user's pushes, list the session status, or delete the session.

They cannot read the Linear token back. No route returns credentials. In the default `minimal` content mode, pushes carry a count and opaque notification ids, so an attacker learns when notifications arrive and nothing more. In `full` mode they would also see issue titles, actor names, and comment snippets.

The app must keep the secret in the Keychain with a `ThisDeviceOnly` accessibility class, so device backups never contain it. Signing out deletes the session, which kills the secret.

### A stranger registers on your relay

Registration needs a valid authorization code for the relay's own OAuth client, so the caller has to be a Linear user who just approved LinUI. With an organization allowlist, the relay revokes grants from any other workspace and refuses them. Without one, anyone with a Linear account can use your relay and your APNs quota. A relay open to the internet should set the allowlist.

The relay does not cap sessions per user. A Linear user who registers many times costs relay CPU and their own Linear rate limit.

### Forged or replayed webhooks

The relay recomputes `Linear-Signature` (HMAC-SHA256 of the raw body) and compares it in constant time. It rejects bodies whose `webhookTimestamp` is more than 60 seconds off. A valid webhook carries no authority beyond "poll this organization's sessions soon". It never carries data to users, and it cannot poll one session more than once per 10 seconds. A replayed or forged webhook can at most cause extra polls.

The webhook route is off unless `LINEAR_WEBHOOK_SECRET` is set.

### Apple, or anyone looking at the lock screen

APNs payloads pass through Apple and appear on the lock screen. The default `RELAY_PUSH_CONTENT=minimal` sends "Linear: New notification" or a count, plus opaque ids. It sets `mutable-content`, so a future notification service extension in the app can fetch details on the device with the app's own token. `full` puts issue identifiers, titles, actor names, and the first 180 characters of a comment in the payload. Choose it knowingly.

### Network attackers

Every outbound call uses TLS: Linear over HTTPS and APNs over HTTP/2 with TLS. Inbound traffic needs TLS at the proxy. Session secrets are 256-bit random values. The relay stores only their SHA-256, so a database leak gives no usable secret.

### Token rotation races

The relay stores a rotated token pair before it uses the new access token. A crash between Linear's response and the database write leaves the old refresh token in the database. Linear answers a replay of that token within 30 minutes with the same new pair, so a restart recovers. After a longer outage the refresh fails, the session moves to `reauth`, and the user re-enables push. Sign-out first stops polling and waits for any poll in flight, then deletes, then revokes. A refresh that lands mid-sign-out cannot leave a fresh grant behind.

### Logs

The relay never logs tokens, session secrets, device tokens, or notification text. Logs carry session ids, HTTP status codes, and APNs reasons. The exception is `APNS_MODE=log`, a development mode that prints the alert title and body in place of sending them. Do not run it with real users.

## Deletion

`DELETE /v1/session` (sign-out):

1. Marks the session inactive so no new poll starts, and waits for any poll in flight.
2. Deletes the session row. A foreign-key cascade deletes its device rows.
3. Revokes the refresh token and the access token at Linear (`/oauth/revoke`, RFC 7009).

Local deletion happens even when Linear is unreachable. The response reports `revoked: false` in that case, and the app should tell the user to revoke the grant in Linear's settings.

SQLite runs with `secure_delete=ON`, so the database file overwrites freed pages. WAL frames that still hold the old row are overwritten on the next checkpoint. Backups taken before sign-out still hold the sealed blobs until they expire. Set backup retention with that in mind.

The relay also retires sessions on its own. A session with no device, or one stuck in `reauth`, for 30 days gets revoked and deleted by the same path. A device that APNs reports as unregistered (HTTP 410 or `BadDeviceToken`) is deleted at once.

## Residual risks we accept

- Host compromise exposes every registered user's read-only grant.
- `full` content mode shows Linear text to Apple and on the lock screen.
- Key rotation means re-registration.
- No per-user session cap.
- Pushes are best effort. APNs may delay or drop them, and the relay does not retry a failed push on the next poll.
