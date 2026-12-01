import type { AlertPayload, PushSender } from "./apns.ts";
import { SCHEDULER_TICK_MS, type PushContent } from "./config.ts";
import {
  LinearAuthError,
  LinearRateLimitError,
  type InboxNotification,
  type LinearClient,
} from "./linear.ts";
import { buildPayload, detectNew } from "./notifications.ts";
import type { Credentials, Session, Store } from "./store.ts";

/** Refresh the access token when it has less than this left. */
const REFRESH_LEAD_MS = 5 * 60 * 1000;
const MAX_BACKOFF_MS = 15 * 60 * 1000;
/** Webhook-triggered polls never run closer together than this for one session. */
export const MIN_TRIGGERED_GAP_MS = 10_000;
const BATCH = 8;
/** Sessions without a device, or stuck waiting for re-authorization, are revoked and deleted after this. */
export const STALE_SESSION_MS = 30 * 24 * 60 * 60 * 1000;
const SWEEP_INTERVAL_MS = 60 * 60 * 1000;

export interface PollerOptions {
  pollIntervalMs: number;
  pushContent: PushContent;
  now?: () => number;
  log?: (line: string) => void;
}

/**
 * Polls each registered user's inbox and pushes what is new.
 *
 * Every active session with a device is polled every `pollIntervalMs`; the
 * scheduler checks for due sessions every couple of seconds. A Linear webhook
 * can pull the next poll forward. Worst-case latency from notification to
 * APNs is one interval plus one tick plus request time.
 */
export class Poller {
  readonly #inflight = new Map<string, Promise<void>>();
  #timer: ReturnType<typeof setInterval> | null = null;
  #sweepTimer: ReturnType<typeof setInterval> | null = null;
  #ticking: Promise<void> | null = null;
  readonly #now: () => number;
  readonly #log: (line: string) => void;

  constructor(
    private readonly store: Store,
    private readonly linear: LinearClient,
    private readonly sender: PushSender,
    private readonly options: PollerOptions,
  ) {
    this.#now = options.now ?? Date.now;
    this.#log = options.log ?? console.log;
  }

  start(): void {
    this.#timer ??= setInterval(() => void this.tick(), SCHEDULER_TICK_MS);
    this.#sweepTimer ??= setInterval(() => void this.sweep(), SWEEP_INTERVAL_MS);
    void this.sweep();
  }

  async stop(): Promise<void> {
    if (this.#timer) clearInterval(this.#timer);
    if (this.#sweepTimer) clearInterval(this.#sweepTimer);
    this.#timer = null;
    this.#sweepTimer = null;
    await this.#ticking;
  }

  /**
   * Ends a session: stop polling it, wait for a poll in flight (it may rotate
   * the refresh token), delete every row, then revoke the grant at Linear.
   * Deletion does not depend on Linear answering. Returns whether Linear
   * confirmed the revocation.
   */
  async retire(sessionId: string): Promise<boolean> {
    this.store.markReauth(sessionId, this.#now());
    await this.idle(sessionId);
    if (!this.store.session(sessionId)) return false; // already retired by a concurrent call
    const credentials = this.store.credentials(sessionId);
    this.store.deleteSession(sessionId);
    return this.linear.revokeGrant(credentials);
  }

  /** Retires sessions that have had no device, or no valid grant, for 30 days. */
  async sweep(): Promise<number> {
    const stale = this.store.staleSessionIds(this.#now() - STALE_SESSION_MS);
    for (const id of stale) {
      await this.retire(id);
      this.#log(`[sweep] retired stale session ${id}`);
    }
    return stale.length;
  }

  /** Polls every due session. Overlapping calls share one run. */
  tick(): Promise<void> {
    this.#ticking ??= this.#drain().finally(() => {
      this.#ticking = null;
    });
    return this.#ticking;
  }

  /** Resolves once any poll currently running for this session has finished. */
  async idle(sessionId: string): Promise<void> {
    await this.#inflight.get(sessionId);
  }

  async #drain(): Promise<void> {
    const attempted = new Set<string>();
    for (;;) {
      const due = this.store
        .dueSessions(this.#now(), BATCH + attempted.size)
        .filter((session) => !attempted.has(session.id))
        .slice(0, BATCH);
      if (!due.length) return;
      for (const session of due) attempted.add(session.id);
      await Promise.all(due.map((session) => this.#track(session)));
    }
  }

  #track(session: Session): Promise<void> {
    const run = this.poll(session).finally(() => this.#inflight.delete(session.id));
    this.#inflight.set(session.id, run);
    return run;
  }

  /** One poll of one session. Never throws; failures become backoff. */
  async poll(session: Session): Promise<void> {
    const startedAt = this.#now();
    try {
      const nodes = await this.#fetchInbox(session);
      const { fresh, watermark } = detectNew(nodes, session.watermark);
      if (fresh.length) await this.#push(session, fresh);
      this.store.recordPoll(session.id, {
        now: startedAt,
        nextPollAt: startedAt + this.options.pollIntervalMs,
        failures: 0,
        watermark,
      });
    } catch (error) {
      if (error instanceof LinearAuthError) {
        this.store.markReauth(session.id, startedAt);
        this.#log(`[poll] session ${session.id} lost Linear access; waiting for re-authorization`);
        await this.#pushToDevices(session.id, {
          aps: {
            alert: { title: "LinUI", body: "Push notifications paused. Open LinUI to sign in again." },
          },
          linui: { notificationIds: [] },
        });
        return;
      }
      const failures = session.failures + 1;
      const backoff = Math.min(this.options.pollIntervalMs * 2 ** failures, MAX_BACKOFF_MS);
      const delay =
        error instanceof LinearRateLimitError && error.retryAfterMs !== null
          ? Math.max(error.retryAfterMs, this.options.pollIntervalMs)
          : backoff;
      this.store.recordPoll(session.id, {
        now: startedAt,
        nextPollAt: startedAt + delay,
        failures,
      });
      this.#log(`[poll] session ${session.id} failed (${describe(error)}); retry in ${delay} ms`);
    }
  }

  async #fetchInbox(session: Session): Promise<InboxNotification[]> {
    let credentials = this.store.credentials(session.id);
    let refreshed = false;
    if (
      credentials.refreshToken &&
      credentials.expiresAt !== null &&
      credentials.expiresAt - this.#now() < REFRESH_LEAD_MS
    ) {
      credentials = await this.#refresh(session.id, credentials.refreshToken);
      refreshed = true;
    }
    try {
      return await this.linear.inbox(credentials.accessToken);
    } catch (error) {
      if (!(error instanceof LinearAuthError) || refreshed || !credentials.refreshToken) throw error;
      credentials = await this.#refresh(session.id, credentials.refreshToken);
      return this.linear.inbox(credentials.accessToken);
    }
  }

  async #refresh(sessionId: string, refreshToken: string): Promise<Credentials> {
    const credentials = await this.linear.refresh(refreshToken);
    // Store the rotated pair before anything else: the old refresh token is now spent.
    this.store.saveCredentials(sessionId, credentials, this.#now());
    return credentials;
  }

  async #push(session: Session, fresh: InboxNotification[]): Promise<void> {
    const payload = buildPayload(fresh, this.options.pushContent);
    if (payload) await this.#pushToDevices(session.id, payload);
  }

  async #pushToDevices(sessionId: string, payload: AlertPayload): Promise<void> {
    for (const device of this.store.devices(sessionId)) {
      const result = await this.sender.send(device.token, device.environment, payload);
      if (result.kind === "unregistered") {
        this.store.deleteDeviceById(device.id);
        this.#log(`[apns] removed unregistered device from session ${sessionId}`);
      } else if (result.kind === "failed") {
        this.#log(`[apns] push for session ${sessionId} failed: ${result.status} ${result.reason}`);
      }
    }
  }
}

function describe(error: unknown): string {
  return error instanceof Error ? `${error.name}: ${error.message}` : String(error);
}
