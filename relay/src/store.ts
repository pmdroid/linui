import { Database } from "bun:sqlite";
import { mkdirSync } from "node:fs";
import { dirname } from "node:path";
import type { Vault } from "./crypto.ts";

export interface Credentials {
  accessToken: string;
  /** Null for legacy long-lived Linear tokens that have no refresh token. */
  refreshToken: string | null;
  /** Epoch milliseconds, or null when Linear did not send `expires_in`. */
  expiresAt: number | null;
  scope: string;
}

export interface Watermark {
  /** `createdAt` (epoch ms) of the newest notification already handled. */
  at: number;
  /** Ids already handled whose `createdAt` equals `at`, to break ties. */
  ids: string[];
}

export type SessionStatus = "active" | "reauth";

export interface Session {
  id: string;
  linearUserId: string;
  organizationId: string;
  status: SessionStatus;
  watermark: Watermark;
  nextPollAt: number;
  lastPolledAt: number | null;
  failures: number;
  createdAt: number;
}

export type ApnsEnvironment = "production" | "sandbox";

export interface Device {
  id: string;
  token: string;
  environment: ApnsEnvironment;
}

interface SessionRow {
  id: string;
  linear_user_id: string;
  organization_id: string;
  status: SessionStatus;
  watermark_at: number;
  watermark_ids: string;
  next_poll_at: number;
  last_polled_at: number | null;
  failures: number;
  created_at: number;
}

const SCHEMA = `
CREATE TABLE IF NOT EXISTS sessions (
  id TEXT PRIMARY KEY,
  secret_hash TEXT NOT NULL UNIQUE,
  linear_user_id TEXT NOT NULL,
  organization_id TEXT NOT NULL,
  credentials BLOB NOT NULL,
  status TEXT NOT NULL DEFAULT 'active',
  watermark_at INTEGER NOT NULL,
  watermark_ids TEXT NOT NULL DEFAULT '[]',
  next_poll_at INTEGER NOT NULL,
  last_polled_at INTEGER,
  failures INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS sessions_due ON sessions (status, next_poll_at);
CREATE INDEX IF NOT EXISTS sessions_organization ON sessions (organization_id);
CREATE TABLE IF NOT EXISTS devices (
  id TEXT PRIMARY KEY,
  session_id TEXT NOT NULL REFERENCES sessions (id) ON DELETE CASCADE,
  token BLOB NOT NULL,
  environment TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS devices_session ON devices (session_id);
`;

/**
 * SQLite persistence. Linear credentials and APNs device tokens are sealed by
 * the vault before they reach the database; session secrets are stored only as
 * hashes. `secure_delete` overwrites deleted rows so sign-out leaves no
 * recoverable token bytes in free pages.
 */
export class Store {
  readonly #db: Database;
  readonly #vault: Vault;

  constructor(path: string, vault: Vault) {
    if (path !== ":memory:") mkdirSync(dirname(path), { recursive: true });
    this.#db = new Database(path, { create: true, strict: true });
    this.#db.run("PRAGMA journal_mode = WAL");
    this.#db.run("PRAGMA foreign_keys = ON");
    this.#db.run("PRAGMA secure_delete = ON");
    this.#db.run(SCHEMA);
    this.#vault = vault;
  }

  close(): void {
    this.#db.close();
  }

  createSession(input: {
    id: string;
    secretHash: string;
    linearUserId: string;
    organizationId: string;
    credentials: Credentials;
    now: number;
  }): void {
    this.#db
      .query(
        `INSERT INTO sessions (id, secret_hash, linear_user_id, organization_id, credentials,
           watermark_at, next_poll_at, created_at, updated_at)
         VALUES ($id, $secretHash, $userId, $organizationId, $credentials, $now, $now, $now, $now)`,
      )
      .run({
        id: input.id,
        secretHash: input.secretHash,
        userId: input.linearUserId,
        organizationId: input.organizationId,
        credentials: this.#sealCredentials(input.id, input.credentials),
        now: input.now,
      });
  }

  sessionBySecretHash(secretHash: string): Session | null {
    const row = this.#db
      .query<SessionRow, [string]>("SELECT * FROM sessions WHERE secret_hash = ?")
      .get(secretHash);
    return row ? toSession(row) : null;
  }

  session(id: string): Session | null {
    const row = this.#db.query<SessionRow, [string]>("SELECT * FROM sessions WHERE id = ?").get(id);
    return row ? toSession(row) : null;
  }

  credentials(sessionId: string): Credentials {
    const row = this.#db
      .query<{ credentials: Uint8Array }, [string]>("SELECT credentials FROM sessions WHERE id = ?")
      .get(sessionId);
    if (!row) throw new Error("Unknown session.");
    return JSON.parse(this.#vault.open(row.credentials, `session:${sessionId}`)) as Credentials;
  }

  saveCredentials(sessionId: string, credentials: Credentials, now: number): void {
    this.#db
      .query("UPDATE sessions SET credentials = ?, updated_at = ? WHERE id = ?")
      .run(this.#sealCredentials(sessionId, credentials), now, sessionId);
  }

  /** Removes the session and, through the foreign key, every device registered to it. */
  deleteSession(id: string): void {
    this.#db.query("DELETE FROM sessions WHERE id = ?").run(id);
  }

  /**
   * Registers or moves a device token to this session. A token belongs to one
   * session at a time, so re-registering after sign-in never fans pushes out
   * from a stale session. When the session had no devices, the watermark moves
   * to `now`: nobody was listening, so the backlog is not pushed.
   */
  upsertDevice(sessionId: string, token: string, environment: ApnsEnvironment, now: number): void {
    const id = this.#vault.index(token);
    this.#db.transaction(() => {
      if (this.deviceCount(sessionId) === 0) {
        this.#db
          .query("UPDATE sessions SET watermark_at = ?, watermark_ids = '[]' WHERE id = ?")
          .run(now, sessionId);
      }
      this.#db
        .query(
          `INSERT INTO devices (id, session_id, token, environment, created_at, updated_at)
           VALUES ($id, $sessionId, $token, $environment, $now, $now)
           ON CONFLICT (id) DO UPDATE SET session_id = excluded.session_id, token = excluded.token,
             environment = excluded.environment, updated_at = excluded.updated_at`,
        )
        .run({
          id,
          sessionId,
          token: this.#vault.seal(token, `device:${id}`),
          environment,
          now,
        });
    })();
  }

  deleteDevice(sessionId: string, token: string): boolean {
    const result = this.#db
      .query("DELETE FROM devices WHERE id = ? AND session_id = ?")
      .run(this.#vault.index(token), sessionId);
    return result.changes > 0;
  }

  deleteDeviceById(id: string): void {
    this.#db.query("DELETE FROM devices WHERE id = ?").run(id);
  }

  devices(sessionId: string): Device[] {
    return this.#db
      .query<{ id: string; token: Uint8Array; environment: ApnsEnvironment }, [string]>(
        "SELECT id, token, environment FROM devices WHERE session_id = ? ORDER BY created_at",
      )
      .all(sessionId)
      .map((row) => ({
        id: row.id,
        token: this.#vault.open(row.token, `device:${row.id}`),
        environment: row.environment,
      }));
  }

  deviceCount(sessionId: string): number {
    return this.#db
      .query<{ count: number }, [string]>("SELECT count(*) AS count FROM devices WHERE session_id = ?")
      .get(sessionId)!.count;
  }

  /** Active sessions with at least one device whose next poll is due. */
  dueSessions(now: number, limit: number): Session[] {
    return this.#db
      .query<SessionRow, [number, number]>(
        `SELECT * FROM sessions s
         WHERE s.status = 'active' AND s.next_poll_at <= ?
           AND EXISTS (SELECT 1 FROM devices d WHERE d.session_id = s.id)
         ORDER BY s.next_poll_at LIMIT ?`,
      )
      .all(now, limit)
      .map(toSession);
  }

  recordPoll(
    sessionId: string,
    update: { now: number; nextPollAt: number; failures: number; watermark?: Watermark },
  ): void {
    if (update.watermark) {
      this.#db
        .query(
          `UPDATE sessions SET last_polled_at = ?, next_poll_at = ?, failures = ?, watermark_at = ?,
             watermark_ids = ?, updated_at = ? WHERE id = ?`,
        )
        .run(
          update.now,
          update.nextPollAt,
          update.failures,
          update.watermark.at,
          JSON.stringify(update.watermark.ids),
          update.now,
          sessionId,
        );
    } else {
      this.#db
        .query(
          "UPDATE sessions SET last_polled_at = ?, next_poll_at = ?, failures = ?, updated_at = ? WHERE id = ?",
        )
        .run(update.now, update.nextPollAt, update.failures, update.now, sessionId);
    }
  }

  /**
   * Sessions nobody can receive pushes for: no device left, or waiting for
   * re-authorization, and untouched since `before`.
   */
  staleSessionIds(before: number): string[] {
    return this.#db
      .query<{ id: string }, [number]>(
        `SELECT id FROM sessions s
         WHERE s.updated_at < ?
           AND (s.status = 'reauth' OR NOT EXISTS (SELECT 1 FROM devices d WHERE d.session_id = s.id))`,
      )
      .all(before)
      .map((row) => row.id);
  }

  markReauth(sessionId: string, now: number): void {
    this.#db
      .query("UPDATE sessions SET status = 'reauth', updated_at = ? WHERE id = ?")
      .run(now, sessionId);
  }

  /**
   * Pulls the next poll forward for every active session in an organization,
   * but never sooner than `minGapMs` after that session's last poll.
   * Returns how many sessions were moved.
   */
  wakeOrganization(organizationId: string, now: number, minGapMs: number): number {
    return this.#db
      .query(
        `UPDATE sessions
         SET next_poll_at = max($now, coalesce(last_polled_at, 0) + $gap)
         WHERE organization_id = $organizationId AND status = 'active'
           AND next_poll_at > max($now, coalesce(last_polled_at, 0) + $gap)`,
      )
      .run({ now, gap: minGapMs, organizationId }).changes;
  }

  #sealCredentials(sessionId: string, credentials: Credentials): Buffer {
    return this.#vault.seal(JSON.stringify(credentials), `session:${sessionId}`);
  }
}

function toSession(row: SessionRow): Session {
  return {
    id: row.id,
    linearUserId: row.linear_user_id,
    organizationId: row.organization_id,
    status: row.status,
    watermark: { at: row.watermark_at, ids: JSON.parse(row.watermark_ids) as string[] },
    nextPollAt: row.next_poll_at,
    lastPolledAt: row.last_polled_at,
    failures: row.failures,
    createdAt: row.created_at,
  };
}
